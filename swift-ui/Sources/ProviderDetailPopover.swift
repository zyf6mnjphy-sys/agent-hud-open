import SwiftUI
import Charts

/// Sleek XStats-style narrow vertical high-density AI detail panel (320pt wide, zero scroll).
struct ProviderDetailPopoverView: View {
    let vendor: String
    @ObservedObject var store: EngineStore
    let onOpenStats: (String?) -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    private var accent: Color { ProviderStyle.accentColor(for: vendor) }

    var body: some View {
        let group = store.group(for: vendor)
        let stats = store.providerStats[vendor]
        let sessions = store.sessions(for: vendor).filter { ($0.title?.isEmpty == false) || $0.isRunning }

        VStack(alignment: .leading, spacing: 8) {
            compactHeader(group: group)

            if let warn = group?.warning ?? (group?.stale == true ? group?.notice : nil), !warn.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.orange)
                    Text(warn).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                .help(warn)
            }

            // 1. Compact Vertical Quota Rows (XStats Metric List) + Reset Credits
            if let quotas = group?.quotas, !quotas.isEmpty {
                VStack(spacing: 6) {
                    ForEach(quotas) { q in
                        SlimQuotaRow(quota: q, showRemaining: store.showRemaining)
                    }
                    if let rc = group?.resetCredits {
                        Divider().opacity(0.35)
                        resetCreditsRow(rc)
                    }
                }
                .padding(8)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if let rc = group?.resetCredits {
                resetCreditsRow(rc)
                    .padding(8)
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            // 1.5 Real-Time Quota Consumption Line Chart
            QuotaLineChartBlock(
                store: store,
                currentQuotas: group?.quotas ?? [],
                accentColor: accent
            )

            // 2. Dense Usage + Both Heatmaps + Slim Lists
            if let stats {
                slimKPIStrip(stats: stats)
                slimHeatmapsBlock(stats: stats)
                slimModelsBlock(stats: stats)
                if !sessions.isEmpty {
                    slimSessionsBlock(sessions: sessions)
                }
            } else {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("正在同步统计与热力图…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(8)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
            }
        }
        .padding(10)
        .frame(width: 320)
        .onAppear {
            if store.quotaHistory == nil {
                store.fetchQuotaHistory(range: store.quotaChartRange)
            }
            store.ensureFreshProviderStats(vendor: vendor)
        }
    }

    // MARK: - Compact Header

    private func compactHeader(group: EngineStore.ProviderQuotaGroup?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if let nsIcon = VendorIconLoader.tintedIcon(for: vendor, size: 14, color: ProviderStyle.accentNSColor(for: vendor)) {
                    Image(nsImage: nsIcon)
                        .resizable()
                        .frame(width: 14, height: 14)
                } else {
                    Circle().fill(accent).frame(width: 8, height: 8)
                }

                Text(ProviderStyle.displayName(for: vendor))
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 4)

                Button {
                    store.showRemaining.toggle()
                    store.setSetting(key: "quotaDisplay", value: store.showRemaining ? "remaining" : "consumed")
                } label: {
                    Text(store.showRemaining ? "剩%" : "用%")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("切换显示已用/剩余%")

                iconBtn("arrow.clockwise", help: "刷新") {
                    store.refreshNow()
                    store.fetchQuotaHistory(range: store.quotaChartRange)
                    store.fetchProviderDetailStats(vendor: vendor)
                }
                iconBtn("chart.bar.xaxis", help: "全部统计与年度热力图") {
                    onOpenStats(vendor)
                }
                iconBtn("gearshape", help: "设置") {
                    onOpenSettings()
                }
                iconBtn("arrow.down.circle", help: "检查更新…") {
                    MacUpdater.shared.check()
                }
                .accessibilityLabel("检查更新…")
                iconBtn("power", help: "退出") {
                    onQuit()
                }
            }

            let hasPlan = (group?.planLabel?.isEmpty == false)
            let hasAcc = (group?.accountLabel?.isEmpty == false)
            let isStale = (group?.stale == true)
            if hasPlan || hasAcc || isStale {
                HStack(spacing: 5) {
                    if let plan = group?.planLabel, !plan.isEmpty {
                        Text(plan)
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(accent.opacity(0.16), in: Capsule())
                            .foregroundStyle(accent)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    if isStale {
                        Text("过期")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    if let acc = group?.accountLabel, !acc.isEmpty {
                        Text(acc)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(.leading, 20)
            }
        }
    }

    private func iconBtn(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
                .frame(width: 20, height: 19)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Reset Credits (e.g. Codex Earned Usage Resets)

    private func resetCreditsRow(_ rc: ResetCredits) -> some View {
        let items = rc.credits ?? []
        let expirySummary: String = {
            if items.isEmpty { return rc.availableCount > 0 ? "可用" : "暂无" }
            return items.prefix(3).map { item in
                guard let date = Formatters.parseISO(item.expiresAt) else { return "无过期时间" }
                return "\(Formatters.shortDateFormatter.string(from: date))到期(\(Formatters.resetCountdown(item.expiresAt)))"
            }.joined(separator: " · ")
        }()

        return HStack(spacing: 5) {
            Image(systemName: "ticket.fill")
                .font(.system(size: 10))
                .foregroundStyle(rc.availableCount > 0 ? accent : .secondary)
            Text("重置卡")
                .font(.system(size: 10.5, weight: .semibold))
            Text("×\(rc.availableCount)")
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background((rc.availableCount > 0 ? accent : Color.secondary).opacity(0.16), in: Capsule())
                .foregroundStyle(rc.availableCount > 0 ? accent : .secondary)
            Spacer(minLength: 4)
            Text(expirySummary)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    // MARK: - 3-Col Slim KPI Strip

    private func slimKPIStrip(stats: StatisticsResponse) -> some View {
        let periods = stats.recent ?? []
        let today = periods.first { $0.id == "today" }?.totals
        let week = periods.first { $0.id == "7d" }?.totals
        let month = periods.first { $0.id == "30d" }?.totals

        return HStack(spacing: 0) {
            kpiCell(title: "今日", tok: today?.selectedTokens ?? 0, usd: today?.usdCost ?? 0)
            Divider().frame(height: 24)
            kpiCell(title: "7天", tok: week?.selectedTokens ?? 0, usd: week?.usdCost ?? 0)
            Divider().frame(height: 24)
            kpiCell(title: "30天", tok: month?.selectedTokens ?? 0, usd: month?.usdCost ?? 0)
        }
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func kpiCell(title: String, tok: Int64, usd: Double) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
            Text(Formatters.formatTokens(tok))
                .font(.system(size: 12, weight: .bold, design: .monospaced))
            Text(Formatters.formatUSD(usd))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
    }

    // MARK: - Slim Stacked Heatmaps (18-Week DayCalendar + 7x24 Hourly)

    private func slimHeatmapsBlock(stats: StatisticsResponse) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SlimDayHeatmapView(buckets: stats.buckets, weeksCount: 18, accentColor: accent)
            if let hm = stats.heatmap {
                Divider().opacity(0.35)
                SlimHourlyHeatmapView(heatmap: hm, accentColor: accent)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Slim Top Models (Non-Zero Only, Max 3 Rows)

    @ViewBuilder
    private func slimModelsBlock(stats: StatisticsResponse) -> some View {
        let month = stats.recent?.first { $0.id == "30d" }
        let validModels = (month?.models ?? [])
            .filter { $0.selectedTokens > 0 || $0.usdCost > 0 }
            .sorted { $0.usdCost > $1.usdCost }
            .prefix(3)

        if !validModels.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("主要模型（30天）")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let hitRate = month?.totals.tokenCacheHitRate {
                        Text("缓存命中 \(Int(round(hitRate * 100)))%")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                Grid(alignment: .trailing, horizontalSpacing: 6, verticalSpacing: 4) {
                    ForEach(Array(validModels)) { m in
                        GridRow {
                            Text(m.name)
                                .font(.system(size: 10.5))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(Formatters.formatTokens(m.selectedTokens))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .fixedSize()
                            Text(Formatters.formatUSD(m.usdCost))
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .fixedSize()
                        }
                    }
                }
                .lineLimit(1)
            }
            .padding(8)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    // MARK: - Slim Recent Sessions (Max 3 Rows)

    private func slimSessionsBlock(sessions: [SessionItem]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("近期会话")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            ForEach(sessions.prefix(3)) { s in
                HStack(spacing: 5) {
                    Circle()
                        .fill(s.isRunning ? Color.green : Color.secondary.opacity(0.35))
                        .frame(width: 5, height: 5)
                    Text(s.title?.isEmpty == false ? s.title! : s.id)
                        .font(.system(size: 10.5))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(Formatters.relativeTime(s.updatedAt))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Real-Time Quota Consumption Line Chart

private struct QuotaLineChartBlock: View {
    @ObservedObject var store: EngineStore
    let currentQuotas: [QuotaItem]
    let accentColor: Color

    private var chartModel: QuotaChartModel {
        let palette = ProviderStyle.quotaWindowColors(accent: accentColor)
        let windows = currentQuotas.prefix(4).enumerated().map { index, quota in
            QuotaChartModel.Window(quota: quota, label: quota.displayLabel, color: palette[index])
        }
        return QuotaChartModel(windows: windows, history: store.quotaHistory,
                               range: store.quotaChartRange, showRemaining: store.showRemaining)
    }

    var body: some View {
        let model = chartModel

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(store.showRemaining ? "剩余额度曲线" : "额度消耗曲线")
                    .font(.system(size: 10, weight: .semibold))
                Spacer()
                HStack(spacing: 2) {
                    ForEach(QuotaChartRange.allCases) { r in
                        Button {
                            store.fetchQuotaHistory(range: r)
                        } label: {
                            Text(r.rawValue)
                                .font(.system(size: 8.5, weight: store.quotaChartRange == r ? .bold : .medium, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(
                                    store.quotaChartRange == r ? accentColor.opacity(0.22) : Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 3.5)
                                )
                                .foregroundStyle(store.quotaChartRange == r ? accentColor : .secondary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if model.points.isEmpty {
                Text("暂无采样点")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 58)
            } else {
                Chart {
                    ForEach(model.resets, id: \.self) { rd in
                        RuleMark(x: .value("重置", rd))
                            .lineStyle(StrokeStyle(lineWidth: 0.75, dash: [2, 2]))
                            .foregroundStyle(Color.secondary.opacity(0.4))
                    }

                    ForEach(model.points) { pt in
                        LineMark(
                            x: .value("时间", pt.date),
                            y: .value("%", pt.value),
                            series: .value("窗口", pt.seriesKey)
                        )
                        .foregroundStyle(pt.color)
                        .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)

                        if pt.showsMarker {
                            PointMark(x: .value("时间", pt.date), y: .value("%", pt.value))
                                .foregroundStyle(pt.color)
                                .symbolSize(12)
                        }

                        if model.legend.count == 1 {
                            AreaMark(
                                x: .value("时间", pt.date),
                                y: .value("%", pt.value),
                                series: .value("窗口", pt.seriesKey)
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [pt.color.opacity(0.24), pt.color.opacity(0.02)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .interpolationMethod(.monotone)
                        }
                    }
                }
                .chartXScale(domain: model.xStart...model.xEnd)
                .chartYScale(domain: 0...model.yMax)
                .chartLegend(.hidden)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, model.yMax / 2, model.yMax]) { val in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                            .foregroundStyle(Color.primary.opacity(0.08))
                        AxisValueLabel {
                            if let v = val.as(Double.self) {
                                Text("\(Int(v))%")
                                    .font(.system(size: 8, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisValueLabel {
                            if let d = value.as(Date.self) {
                                Text(store.quotaChartRange == .week ? Formatters.shortDateFormatter.string(from: d) : Formatters.hourMinute24(d))
                                    .font(.system(size: 8, design: .monospaced))
                            }
                        }
                    }
                }
                .frame(height: 68)
            }

            if !model.legend.isEmpty {
                let useShort = model.legend.count >= 3
                HStack(spacing: 6) {
                    ForEach(Array(model.legend.enumerated()), id: \.offset) { _, item in
                        HStack(spacing: 2.5) {
                            Circle().fill(item.color).frame(width: 5, height: 5)
                            Text("\(useShort ? shortLegendLabel(item.label) : item.label) \(Int(round(item.latest)))%")
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func shortLegendLabel(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("gemini") && lower.contains("5h") { return "G5h" }
        if lower.contains("gemini") && (lower.contains("7d") || lower.contains("week")) { return "G7d" }
        if lower.contains("3rd") && lower.contains("5h") { return "3P5h" }
        if lower.contains("3rd") && (lower.contains("7d") || lower.contains("week")) { return "3P7d" }
        if lower.contains("5h") { return "5h" }
        if lower.contains("week") || lower.contains("7d") { return "7d" }
        return String(raw.prefix(5))
    }
}

// MARK: - Slim Quota Row (XStats Style)

private struct SlimQuotaRow: View {
    let quota: QuotaItem
    let showRemaining: Bool

    var body: some View {
        let pct = showRemaining ? quota.remainingPercent : quota.clampedUsedPercent
        let barColor = ProviderStyle.quotaBarColor(usedPercent: quota.clampedUsedPercent, status: quota.status)

        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(quota.displayLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let burn = quota.metrics?.burnRatePctPerHour, burn > 0.1 {
                    Text(String(format: "%.1f%%/h", burn))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Text(Formatters.resetCountdown(quota.resetAt))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text(String(format: "%.0f%%", pct))
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(quota.isStale ? .secondary : barColor)
                    .frame(width: 34, alignment: .trailing)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.09))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(pct > 0 ? 2.5 : 0, geo.size.width * CGFloat(pct / 100.0)))
                }
            }
            .frame(height: 4)
        }
    }
}

// MARK: - Slim Heatmaps Tuned for 320pt Width

private struct SlimDayHeatmapView: View {
    let buckets: [StatisticsBucket]
    let weeksCount: Int
    let accentColor: Color
    @State private var hovered: DayHeatmapCell?

    private var data: (weeks: [[DayHeatmapCell]], cuts: [Int64], active: Int, streak: Int, peak: DayHeatmapCell?) {
        var byKey: [String: (tokens: Int64, cost: Double, sessions: Int)] = [:]
        for b in buckets {
            if let d = Formatters.parseISO(b.timestamp) {
                let k = Formatters.dayKey(d)
                let cur = byKey[k] ?? (0, 0, 0)
                byKey[k] = (cur.tokens + b.selectedTokens, cur.cost + (b.costUSD ?? 0), cur.sessions + (b.sessions ?? 0))
            }
        }
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .current
        let today = cal.startOfDay(for: Date())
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
        var streak = 0
        for (i, d) in valid.reversed().enumerated() {
            if d.tokens > 0 { streak += 1 } else if i > 0 { break }
        }
        return (weeks, cuts, act.count, streak, peak)
    }

    private func color(tokens: Int64, cuts: [Int64], future: Bool) -> Color {
        if future { return .clear }
        guard tokens > 0 else { return Color.primary.opacity(0.07) }
        let lv = 1 + cuts.filter { tokens > $0 }.count
        switch lv {
        case 1: return accentColor.opacity(0.28)
        case 2: return accentColor.opacity(0.52)
        case 3: return accentColor.opacity(0.76)
        default: return accentColor.opacity(0.98)
        }
    }

    var body: some View {
        let info = data
        let dayLabels = ["一", "", "三", "", "五", "", "日"]
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("日历热力图")
                    .font(.system(size: 10, weight: .semibold))
                Spacer()
                if let h = hovered {
                    Text("\(Formatters.shortDateFormatter.string(from: h.date)) · \(Formatters.formatTokens(h.tokens)) · \(Formatters.formatUSD(h.costUSD))")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(accentColor)
                } else {
                    Text("活跃 \(info.active)天 · 连续 \(info.streak)天" + (info.peak.map { " · 峰 \(Formatters.formatTokens($0.tokens))" } ?? ""))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            HStack(alignment: .top, spacing: 2.5) {
                VStack(spacing: 2) {
                    ForEach(0..<7, id: \.self) { r in
                        Text(dayLabels[r])
                            .font(.system(size: 7.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 9, height: 10)
                    }
                }
                HStack(spacing: 2) {
                    ForEach(0..<info.weeks.count, id: \.self) { w in
                        VStack(spacing: 2) {
                            ForEach(info.weeks[w]) { cell in
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(color(tokens: cell.tokens, cuts: info.cuts, future: cell.isFuture))
                                    .frame(maxWidth: .infinity, minHeight: 10, maxHeight: 10)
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
        }
    }
}

private struct SlimHourlyHeatmapView: View {
    let heatmap: StatisticsHeatmap
    let accentColor: Color
    @State private var hovered: (day: Int, hour: Int, tokens: Int64)?
    private let days = ["一", "二", "三", "四", "五", "六", "日"]

    private func fill(_ v: Double) -> Color {
        if v <= 0.001 { return Color.primary.opacity(0.06) }
        if v < 0.25 { return accentColor.opacity(0.28) }
        if v < 0.50 { return accentColor.opacity(0.52) }
        if v < 0.75 { return accentColor.opacity(0.76) }
        return accentColor.opacity(0.98)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3.5) {
            HStack {
                Text("7×24 时段")
                    .font(.system(size: 10, weight: .semibold))
                Spacer()
                if let h = hovered {
                    Text("周\(days[h.day]) \(String(format: "%02d:00", h.hour)) · \(Formatters.formatTokens(h.tokens))")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(accentColor)
                } else {
                    Text("0h  6h  12h  18h  23h")
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 1.5) {
                ForEach(0..<min(7, heatmap.intensity.count), id: \.self) { d in
                    HStack(spacing: 1.5) {
                        Text(days[d])
                            .font(.system(size: 7.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 9, alignment: .leading)
                        ForEach(0..<min(24, heatmap.intensity[d].count), id: \.self) { h in
                            let val = heatmap.intensity[d][h]
                            let tok = (d < heatmap.tokens.count && h < heatmap.tokens[d].count) ? heatmap.tokens[d][h] : 0
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(fill(val))
                                .frame(maxWidth: .infinity, minHeight: 7, maxHeight: 7)
                                .onHover { inside in
                                    hovered = inside ? (d, h, tok) : (hovered?.day == d && hovered?.hour == h ? nil : hovered)
                                }
                        }
                    }
                }
            }
        }
    }
}
