import SwiftUI
import Charts

/// High-density, ZERO-SCROLL Total Overview Dashboard following the exact same
/// information-dense design philosophy as the per-AI detail popover.
struct StatisticsWindowView: View {
    @ObservedObject var store: EngineStore

    private var accent: Color {
        if let p = store.statsSelection.provider {
            return ProviderStyle.accentColor(for: p)
        }
        return Color(red: 0.20, green: 0.78, blue: 0.50)
    }

    var body: some View {
        let overview = store.visibleOverviewStatistics
        VStack(spacing: 0) {
            toolbarHeader
            Divider()

            if store.isLoadingStats && overview == nil {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("正在加载总览数据…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let overview {
                let stats = overview.statistics
                VStack(spacing: 8) {
                    // 1. Dense 5-column KPI strip
                    denseKPIBar(stats)

                    // 2. All-AI live quota & reset-credit overview matrix
                    allAIQuotasRow

                    // 3. Side-by-side Charts: Real-Time Quota Curve | Token Trend
                    HStack(spacing: 8) {
                        AllAIQuotaLineChartCard(store: store, selectedProvider: overview.selection.provider, accent: accent)
                        TokenTrendCard(stats: stats, accent: accent, range: overview.selection.range)
                    }
                    .frame(height: 152)

                    // 4. Side-by-side Heatmaps: 24-Week DayCalendar | 7x24 Hourly
                    HStack(spacing: 8) {
                        OverviewDayHeatmapCard(
                            buckets: overview.calendar.buckets,
                            weeksCount: 24,
                            accent: accent,
                            clock: overview.clock
                        )
                        OverviewHourlyHeatmapCard(
                            heatmap: stats.heatmap,
                            accent: accent
                        )
                    }
                    .frame(height: 136)

                    // 5. Side-by-side Breakdown: By Agent | Top Models
                    HStack(spacing: 8) {
                        agentBreakdownCard(stats)
                        topModelsCard(stats)
                    }
                    .frame(maxHeight: .infinity)
                }
                .padding(10)
            } else {
                VStack(spacing: 8) {
                    Text("暂无总览数据").font(.headline)
                    Button("加载数据") {
                        store.fetchStatistics(range: store.statsSelection.range, provider: store.statsSelection.provider)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 920, minHeight: 650)
        .onAppear {
            if store.quotaHistory == nil {
                store.fetchQuotaHistory(range: store.quotaChartRange)
            }
        }
    }

    // MARK: - Compact Toolbar

    private var toolbarHeader: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: HUDIdentity.symbol)
                    .foregroundStyle(accent)
                    .font(.system(size: 13, weight: .bold))
                Text("总览详情")
                    .font(.system(size: 14, weight: .bold))
            }

            Picker("", selection: Binding(
                get: { store.statsSelection.range },
                set: { newRange in
                    store.fetchStatistics(range: newRange, provider: store.statsSelection.provider)
                }
            )) {
                ForEach(StatsRange.allCases) { r in
                    Text(r.rawValue).tag(r)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .frame(width: 290)

            if let avail = store.overviewStatistics?.statistics.available?.providers.filter({ $0.id.lowercased() != "gemini" }), !avail.isEmpty {
                Menu {
                    Button("全部 Agent") {
                        store.fetchStatistics(range: store.statsSelection.range, provider: nil)
                    }
                    Divider()
                    ForEach(avail) { p in
                        Button(p.name) {
                            store.fetchStatistics(range: store.statsSelection.range, provider: p.id)
                        }
                    }
                } label: {
                    Label(
                        store.statsSelection.provider.map { ProviderStyle.displayName(for: $0) } ?? "全部 Agent",
                        systemImage: "line.3.horizontal.decrease.circle"
                    )
                    .font(.system(size: 11.5))
                }
                .controlSize(.small)
            }

            Spacer()

            Button {
                store.includeCacheTokens.toggle()
            } label: {
                Text(store.includeCacheTokens ? "Token：含缓存" : "Token：非缓存")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                store.showRemaining.toggle()
                store.setSetting(key: "quotaDisplay", value: store.showRemaining ? "remaining" : "consumed")
            } label: {
                Text(store.showRemaining ? "限额：剩余%" : "限额：已用%")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            if store.isLoadingStats {
                ProgressView().controlSize(.mini)
            }

            Button {
                store.refreshNow()
                store.fetchQuotaHistory(range: store.quotaChartRange)
                store.fetchStatistics(range: store.statsSelection.range, provider: store.statsSelection.provider)
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
                    .font(.system(size: 11))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - 1. Dense 5-Column KPI Bar

    private func denseKPIBar(_ stats: StatisticsResponse) -> some View {
        let t = stats.totals.tokens
        let nonCache = t.input + t.output + t.cacheWrite + t.reasoning
        let totalWithCache = nonCache + t.cacheRead
        let totalSessions = stats.sessionCount ?? stats.providers.compactMap { $0.sessionCount }.reduce(0, +)
        let today = stats.recent?.first { $0.id == "today" }?.totals

        return HStack(spacing: 0) {
            kpiColumn(
                title: store.includeCacheTokens ? "总 Token（含缓存）" : "非缓存 Token",
                value: Formatters.formatTokens(store.includeCacheTokens ? totalWithCache : nonCache),
                sub: store.includeCacheTokens
                    ? "非缓存 \(Formatters.formatTokens(nonCache))"
                    : "含缓存 \(Formatters.formatTokens(totalWithCache))"
            )
            Divider().frame(height: 28)
            kpiColumn(title: "API 折算费用", value: Formatters.formatUSD(stats.totals.usdCost), sub: "今日 \(Formatters.formatUSD(today?.usdCost ?? 0))")
            Divider().frame(height: 28)
            kpiColumn(title: "缓存读取", value: Formatters.formatTokens(t.cacheRead), sub: "写入 \(Formatters.formatTokens(t.cacheWrite))")
            Divider().frame(height: 28)
            kpiColumn(title: "新增输入 / 输出", value: "\(Formatters.formatTokens(t.input)) / \(Formatters.formatTokens(t.output))", sub: t.reasoning > 0 ? "推理 \(Formatters.formatTokens(t.reasoning))" : "无推理计数")
            Divider().frame(height: 28)
            kpiColumn(title: "活跃会话", value: "\(totalSessions)", sub: "今日 Token \(Formatters.formatTokens(today?.selectedTokens ?? 0))")
        }
        .padding(.vertical, 7)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75))
    }

    private func kpiColumn(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .monospaced))
                .lineLimit(1)
            Text(sub)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
    }

    // MARK: - 2. All-AI Live Quota Overview Row

    private var allAIQuotasRow: some View {
        let groups = store.groupedQuotas
        return HStack(spacing: 8) {
            ForEach(groups) { g in
                let isSelected = store.statsSelection.provider == g.vendor
                let color = ProviderStyle.accentColor(for: g.vendor)
                let palette = ProviderStyle.quotaWindowColors(accent: color)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        if let nsIcon = VendorIconLoader.tintedIcon(for: g.vendor, size: 12, color: ProviderStyle.accentNSColor(for: g.vendor)) {
                            Image(nsImage: nsIcon).resizable().frame(width: 12, height: 12)
                        }
                        Text(g.displayName)
                            .font(.system(size: 11.5, weight: .bold))
                        if let plan = g.planLabel, !plan.isEmpty {
                            Text(plan)
                                .font(.system(size: 8.5, weight: .semibold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 0.5)
                                .background(color.opacity(0.16), in: Capsule())
                                .foregroundStyle(color)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 2)
                        if let rc = g.resetCredits, rc.availableCount > 0 {
                            HStack(spacing: 2) {
                                Image(systemName: "ticket.fill").font(.system(size: 8.5))
                                Text("×\(rc.availableCount)").font(.system(size: 9, weight: .bold, design: .monospaced))
                            }
                            .foregroundStyle(color)
                            .help("可用重置卡 ×\(rc.availableCount)")
                        }
                    }

                    ForEach(Array(g.quotas.prefix(4).enumerated()), id: \.element.id) { index, q in
                        let pct = store.showRemaining ? q.remainingPercent : q.clampedUsedPercent
                        let barColor = ProviderStyle.quotaBarColor(usedPercent: q.clampedUsedPercent, status: q.status)
                        HStack(spacing: 4) {
                            Text(q.compactWindowTag)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(palette[index])
                                .frame(width: 32, alignment: .leading)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.09))
                                    Capsule()
                                        .fill(barColor)
                                        .frame(width: max(pct > 0 ? 2 : 0, geo.size.width * CGFloat(pct / 100.0)))
                                }
                            }
                            .frame(height: 4)
                            Text("\(Int(round(pct)))%")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(q.isStale ? .secondary : barColor)
                                .frame(width: 28, alignment: .trailing)
                            Text(Formatters.resetCountdown(q.resetAt))
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 38, alignment: .trailing)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isSelected ? color : Color.primary.opacity(0.06), lineWidth: isSelected ? 1.5 : 0.75)
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    let next = (store.statsSelection.provider == g.vendor) ? nil : g.vendor
                    store.fetchStatistics(range: store.statsSelection.range, provider: next)
                }
            }
        }
        .frame(height: groups.contains(where: { $0.quotas.count >= 4 }) ? 96 : 82)
    }

    // MARK: - 5. Bottom Breakdown Cards

    private func agentBreakdownCard(_ stats: StatisticsResponse) -> some View {
        let sorted = stats.providers
            .filter { $0.selectedTokens > 0 || $0.usdCost > 0 }
            .sorted { $0.usdCost > $1.usdCost }
        let totalUSD = max(0.0001, sorted.reduce(0) { $0 + $1.usdCost })

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("按 Agent 分布")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                Text("费用占比 · 缓存命中 · Token · 估算")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            if sorted.isEmpty {
                Text("当前时段无数据").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(sorted.prefix(5)) { p in
                    let share = p.usdCost / totalUSD
                    let c = ProviderStyle.accentColor(for: p.id)
                    HStack(spacing: 6) {
                        if let nsIcon = VendorIconLoader.tintedIcon(for: p.id, size: 11, color: ProviderStyle.accentNSColor(for: p.id)) {
                            Image(nsImage: nsIcon).resizable().frame(width: 11, height: 11)
                        } else {
                            Circle().fill(c).frame(width: 7, height: 7)
                        }
                        Text(p.name)
                            .font(.system(size: 11, weight: .medium))
                            .frame(width: 76, alignment: .leading)
                            .lineLimit(1)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule().fill(c).frame(width: max(3, geo.size.width * CGFloat(share)))
                            }
                        }
                        .frame(height: 5)
                        Text(p.tokenCacheHitRate.map { "缓\(Int(round($0 * 100)))%" } ?? "—")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .trailing)
                        Text(Formatters.formatTokens(p.selectedTokens))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .trailing)
                        Text(Formatters.formatUSD(p.usdCost))
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .frame(width: 58, alignment: .trailing)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75))
    }

    private func topModelsCard(_ stats: StatisticsResponse) -> some View {
        let sorted = stats.models
            .filter { $0.selectedTokens > 0 || $0.usdCost > 0 }
            .sorted { $0.usdCost > $1.usdCost }
            .prefix(5)

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("主要模型明细")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                Text("仅展示有效非零模型")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            if sorted.isEmpty {
                Text("当前时段无数据").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(Array(sorted)) { m in
                    let c = ProviderStyle.accentColor(for: m.provider)
                    HStack(spacing: 6) {
                        Text(ProviderStyle.shortTag(for: m.provider))
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(c.opacity(0.16), in: RoundedRectangle(cornerRadius: 3))
                            .foregroundStyle(c)
                        Text(m.name)
                            .font(.system(size: 11))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        Text(Formatters.formatTokens(m.selectedTokens))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .trailing)
                        Text(Formatters.formatUSD(m.usdCost))
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .frame(width: 58, alignment: .trailing)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75))
    }
}

// MARK: - Overview Combined Real-Time Quota Line Chart

private struct AllAIQuotaLineChartCard: View {
    @ObservedObject var store: EngineStore
    let selectedProvider: String?
    let accent: Color

    private var model: QuotaChartModel {
        let groups = store.groupedQuotas.filter { selectedProvider == nil || $0.vendor == selectedProvider }
        var windows: [QuotaChartModel.Window] = []
        for g in groups {
            let color = ProviderStyle.accentColor(for: g.vendor)
            let palette = ProviderStyle.quotaWindowColors(accent: color)
            let targetQuotas = selectedProvider != nil ? Array(g.quotas.prefix(4)) : (g.primaryQuota.map { [$0] } ?? [])
            for (idx, q) in targetQuotas.enumerated() {
                let label = selectedProvider != nil ? q.compactWindowTag : "\(ProviderStyle.shortTag(for: g.vendor))·\(q.compactWindowTag)"
                windows.append(.init(quota: q, label: label, color: palette[idx]))
            }
        }
        return QuotaChartModel(windows: windows, history: store.quotaHistory,
                               range: store.quotaChartRange, showRemaining: store.showRemaining)
    }

    var body: some View {
        let m = model
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(store.showRemaining ? "实时剩余额度曲线" : "实时额度消耗曲线")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                HStack(spacing: 2) {
                    ForEach(QuotaChartRange.allCases) { r in
                        Button {
                            store.fetchQuotaHistory(range: r)
                        } label: {
                            Text(r.rawValue)
                                .font(.system(size: 9, weight: store.quotaChartRange == r ? .bold : .medium, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(store.quotaChartRange == r ? accent.opacity(0.22) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 3.5))
                                .foregroundStyle(store.quotaChartRange == r ? accent : .secondary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Chart {
                ForEach(m.resets, id: \.self) { rd in
                    RuleMark(x: .value("重置", rd))
                        .lineStyle(StrokeStyle(lineWidth: 0.75, dash: [2, 2]))
                        .foregroundStyle(Color.secondary.opacity(0.35))
                }
                ForEach(m.points) { pt in
                    LineMark(
                        x: .value("时间", pt.date),
                        y: .value("%", pt.value),
                        series: .value("曲线", pt.seriesKey)
                    )
                    .foregroundStyle(pt.color)
                    .lineStyle(StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
                    if pt.showsMarker {
                        PointMark(x: .value("时间", pt.date), y: .value("%", pt.value))
                            .foregroundStyle(pt.color)
                            .symbolSize(12)
                    }
                }
            }
            .chartXScale(domain: m.xStart...m.xEnd)
            .chartYScale(domain: 0...m.yMax)
            .chartLegend(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, m.yMax / 2, m.yMax]) { val in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2])).foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel {
                        if let v = val.as(Double.self) {
                            Text("\(Int(v))%").font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisValueLabel {
                        if let d = value.as(Date.self) {
                            Text(store.quotaChartRange == .week ? Formatters.shortDateFormatter.string(from: d) : Formatters.hourMinute24(d))
                                .font(.system(size: 8.5, design: .monospaced))
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .opacity(m.points.isEmpty ? 0 : 1)
            .overlay {
                if m.points.isEmpty {
                    Text("暂无采样点")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                ForEach(Array(m.legend.enumerated()), id: \.offset) { _, item in
                    HStack(spacing: 3) {
                        Circle().fill(item.color).frame(width: 5.5, height: 5.5)
                        Text("\(item.label) \(Int(round(item.latest)))%")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75))
    }
}

// MARK: - Compact Token Trend Card

private struct TokenTrendCard: View {
    let stats: StatisticsResponse
    let accent: Color
    let range: StatsRange

    var body: some View {
        let points: [(date: Date, tokens: Int64)] = stats.buckets.compactMap { b in
            guard let d = Formatters.parseISO(b.timestamp) else { return nil }
            return (d, b.selectedTokens)
        }
        let peakTok = points.map { $0.tokens }.max() ?? 0
        let latest = points.last { $0.tokens > 0 }

        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Token 消耗趋势（\(range.rawValue)）")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                if let latest {
                    let date = Formatters.shortDateFormatter.string(from: latest.date)
                    let time = range == .today ? " \(Formatters.hour24(latest.date))" : ""
                    Text("最近 \(date)\(time) · \(Formatters.formatTokens(latest.tokens))")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Text("峰值 \(Formatters.formatTokens(peakTok))")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            if let first = points.first, let last = points.last {
                let halfBucket: TimeInterval = range == .today ? 1800 : 43200
                Chart(points, id: \.date) { item in
                    BarMark(
                        x: .value("时间", item.date),
                        y: .value("Tokens", item.tokens)
                    )
                    .foregroundStyle(accent.gradient)
                    .cornerRadius(2.5)
                }
                .chartXScale(domain: first.date.addingTimeInterval(-halfBucket)...last.date.addingTimeInterval(halfBucket))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2])).foregroundStyle(Color.primary.opacity(0.08))
                        AxisValueLabel {
                            if let v = value.as(Int64.self) {
                                Text(Formatters.formatTokens(v))
                                    .font(.system(size: 8.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { value in
                        AxisValueLabel {
                            if let d = value.as(Date.self) {
                                Text(range == .today ? Formatters.hour24(d) : Formatters.shortDateFormatter.string(from: d))
                                    .font(.system(size: 8.5, design: .monospaced))
                            }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                Text("当前时段无用量记录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75))
    }
}

// MARK: - Full-Width Side-by-Side Heatmaps (Zero Empty Space)

private struct OverviewDayHeatmapCard: View {
    let buckets: [StatisticsBucket]
    let weeksCount: Int
    let accent: Color
    let clock: StatisticsClock
    @State private var hovered: DayHeatmapCell?

    private var data: (weeks: [[DayHeatmapCell]], cuts: [Int64], active: Int, streak: Int, avg: Int64, peak: DayHeatmapCell?) {
        var byKey: [String: (tokens: Int64, cost: Double, sessions: Int)] = [:]
        for b in buckets {
            if let d = Formatters.parseISO(b.timestamp) {
                let k = Formatters.dayKey(d)
                let cur = byKey[k] ?? (0, 0, 0)
                byKey[k] = (cur.tokens + b.selectedTokens, cur.cost + (b.costUSD ?? 0), cur.sessions + (b.sessions ?? 0))
            }
        }
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = clock.calendar.timeZone
        let today = cal.startOfDay(for: clock.now)
        let wd = cal.component(.weekday, from: today)
        let daysSinceMon = (wd + 5) % 7
        let thisMon = cal.date(byAdding: .day, value: -daysSinceMon, to: today)!
        let firstMon = cal.date(byAdding: .day, value: -(weeksCount - 1) * 7, to: thisMon)!

        var weeks: [[DayHeatmapCell]] = []
        var valid: [DayHeatmapCell] = []
        for w in 0..<weeksCount {
            let ws = cal.date(byAdding: .day, value: w * 7, to: firstMon)!
            var col: [DayHeatmapCell] = []
            for d in 0..<7 {
                let day = cal.date(byAdding: .day, value: d, to: ws)!
                let k = Formatters.dayKey(day)
                let e = byKey[k]
                let cell = DayHeatmapCell(key: k, date: day, tokens: e?.tokens ?? 0, costUSD: e?.cost ?? 0, sessions: e?.sessions ?? 0, isFuture: day > today)
                col.append(cell)
                if !cell.isFuture { valid.append(cell) }
            }
            weeks.append(col)
        }
        let pos = valid.map { $0.tokens }.filter { $0 > 0 }.sorted()
        let cuts: [Int64] = pos.isEmpty ? [] : [
            pos[min(pos.count - 1, Int(Double(pos.count) * 0.25))],
            pos[min(pos.count - 1, Int(Double(pos.count) * 0.50))],
            pos[min(pos.count - 1, Int(Double(pos.count) * 0.75))]
        ]
        let act = valid.filter { $0.tokens > 0 }
        let peak = act.max(by: { $0.tokens < $1.tokens })
        let avg: Int64 = act.isEmpty ? 0 : act.reduce(0) { $0 + $1.tokens } / Int64(act.count)
        var streak = 0
        for (i, d) in valid.reversed().enumerated() {
            if d.tokens > 0 { streak += 1 } else if i > 0 { break }
        }
        return (weeks, cuts, act.count, streak, avg, peak)
    }

    private func color(tokens: Int64, cuts: [Int64], future: Bool) -> Color {
        if future { return .clear }
        guard tokens > 0 else { return Color.primary.opacity(0.07) }
        let lv = 1 + cuts.filter { tokens > $0 }.count
        switch lv {
        case 1: return accent.opacity(0.28)
        case 2: return accent.opacity(0.52)
        case 3: return accent.opacity(0.76)
        default: return accent.opacity(0.98)
        }
    }

    var body: some View {
        let info = data
        let dayLabels = ["一", "", "三", "", "五", "", "日"]
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text("日历热力图（近 \(weeksCount) 周）")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                if let h = hovered {
                    Text("\(h.key) · \(Formatters.formatTokens(h.tokens)) · \(Formatters.formatUSD(h.costUSD))")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(accent)
                } else {
                    Text("活跃 \(info.active)天 · 连续 \(info.streak)天 · 均 \(Formatters.formatTokens(info.avg))" + (info.peak.map { " · 峰 \(Formatters.shortDateFormatter.string(from: $0.date)) \(Formatters.formatTokens($0.tokens))" } ?? ""))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            HStack(alignment: .top, spacing: 3) {
                VStack(spacing: 2.5) {
                    ForEach(0..<7, id: \.self) { r in
                        Text(dayLabels[r])
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 11, maxWidth: 11, maxHeight: .infinity)
                    }
                }
                HStack(spacing: 2.5) {
                    ForEach(0..<info.weeks.count, id: \.self) { w in
                        VStack(spacing: 2.5) {
                            ForEach(info.weeks[w]) { cell in
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(color(tokens: cell.tokens, cuts: info.cuts, future: cell.isFuture))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .onHover { inside in
                                        if !cell.isFuture {
                                            hovered = inside ? cell : (hovered?.key == cell.key ? nil : hovered)
                                        }
                                    }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75))
    }
}

private struct OverviewHourlyHeatmapCard: View {
    let heatmap: StatisticsHeatmap?
    let accent: Color
    @State private var hovered: (day: Int, hour: Int, tokens: Int64)?
    private let days = ["一", "二", "三", "四", "五", "六", "日"]

    private func fill(_ v: Double) -> Color {
        if v <= 0.001 { return Color.primary.opacity(0.06) }
        if v < 0.25 { return accent.opacity(0.28) }
        if v < 0.50 { return accent.opacity(0.52) }
        if v < 0.75 { return accent.opacity(0.76) }
        return accent.opacity(0.98)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("7×24 时段热力图")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                if let h = hovered {
                    Text("周\(days[h.day]) \(String(format: "%02d:00", h.hour)) · \(Formatters.formatTokens(h.tokens))")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(accent)
                } else {
                    Text("0h · 6h · 12h · 18h · 23h")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            if let hm = heatmap {
                VStack(spacing: 2) {
                    ForEach(0..<min(7, hm.intensity.count), id: \.self) { d in
                        HStack(spacing: 2) {
                            Text(days[d])
                                .font(.system(size: 8))
                                .foregroundStyle(.secondary)
                                .frame(width: 11, alignment: .leading)
                            ForEach(0..<min(24, hm.intensity[d].count), id: \.self) { h in
                                let val = hm.intensity[d][h]
                                let tok = (d < hm.tokens.count && h < hm.tokens[d].count) ? hm.tokens[d][h] : 0
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(fill(val))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .onHover { inside in
                                        hovered = inside ? (d, h, tok) : (hovered?.day == d && hovered?.hour == h ? nil : hovered)
                                    }
                            }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                Text("暂无时段热力图数据")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75))
    }
}
