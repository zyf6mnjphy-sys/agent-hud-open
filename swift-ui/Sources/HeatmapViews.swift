import SwiftUI

// MARK: - Daily Contribution Heatmap (DayCalendar style, Monday-first weeks)

struct DayHeatmapCell: Identifiable {
    let key: String
    let date: Date
    let tokens: Int64
    let costUSD: Double
    let sessions: Int
    let isFuture: Bool

    var id: String { key }
}

struct DayCalendarHeatmapView: View {
    let buckets: [StatisticsBucket]
    let weeksCount: Int
    let accentColor: Color
    let compact: Bool

    @State private var hoveredDay: DayHeatmapCell?

    private var gridData: (weeks: [[DayHeatmapCell]], cuts: [Int64], activeDays: Int, streak: Int, avgTokens: Int64, peakDay: DayHeatmapCell?) {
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
        // Monday of current week
        let weekday = cal.component(.weekday, from: today) // 1=Sun, 2=Mon...
        let daysSinceMon = (weekday + 5) % 7
        let thisMonday = cal.date(byAdding: .day, value: -daysSinceMon, to: today)!
        let firstMonday = cal.date(byAdding: .day, value: -(weeksCount - 1) * 7, to: thisMonday)!

        var weeks: [[DayHeatmapCell]] = []
        var allNonFuture: [DayHeatmapCell] = []
        for w in 0..<weeksCount {
            let weekStart = cal.date(byAdding: .day, value: w * 7, to: firstMonday)!
            var col: [DayHeatmapCell] = []
            for d in 0..<7 {
                let day = cal.date(byAdding: .day, value: d, to: weekStart)!
                let k = Formatters.dayKey(day)
                let entry = byKey[k]
                let cell = DayHeatmapCell(
                    key: k,
                    date: day,
                    tokens: entry?.tokens ?? 0,
                    costUSD: entry?.cost ?? 0,
                    sessions: entry?.sessions ?? 0,
                    isFuture: day > today
                )
                col.append(cell)
                if !cell.isFuture { allNonFuture.append(cell) }
            }
            weeks.append(col)
        }

        let positive = allNonFuture.map { $0.tokens }.filter { $0 > 0 }.sorted()
        let cuts: [Int64]
        if positive.isEmpty {
            cuts = []
        } else {
            func at(_ p: Double) -> Int64 {
                positive[min(positive.count - 1, Int(floor(p * Double(positive.count))))]
            }
            cuts = [at(0.25), at(0.50), at(0.75)]
        }

        let active = allNonFuture.filter { $0.tokens > 0 }
        let peak = active.max(by: { $0.tokens < $1.tokens })
        let avg: Int64 = active.isEmpty ? 0 : active.reduce(0) { $0 + $1.tokens } / Int64(active.count)

        var streak = 0
        for (idx, day) in allNonFuture.reversed().enumerated() {
            if day.tokens > 0 {
                streak += 1
            } else if idx > 0 {
                break
            }
        }

        return (weeks, cuts, active.count, streak, avg, peak)
    }

    private func level(for tokens: Int64, cuts: [Int64]) -> Int {
        guard tokens > 0 else { return 0 }
        return 1 + cuts.filter { tokens > $0 }.count
    }

    private func cellColor(level: Int, isFuture: Bool) -> Color {
        if isFuture { return Color.clear }
        switch level {
        case 0: return Color.primary.opacity(0.07)
        case 1: return accentColor.opacity(0.28)
        case 2: return accentColor.opacity(0.52)
        case 3: return accentColor.opacity(0.76)
        default: return accentColor.opacity(0.98)
        }
    }

    var body: some View {
        let info = gridData
        let cellSize: CGFloat = compact ? 11.5 : 13
        let gap: CGFloat = compact ? 2.5 : 3
        let dayLabels = ["一", "", "三", "", "五", "", "日"]

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("日历热力图（近 \(weeksCount) 周）")
                    .font(.system(size: compact ? 11.5 : 13, weight: .semibold))
                Spacer()
                if let h = hoveredDay {
                    Text("\(h.key) · \(Formatters.formatTokens(h.tokens)) · \(Formatters.formatUSD(h.costUSD))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(accentColor)
                } else {
                    legendView
                }
            }

            HStack(alignment: .top, spacing: 4) {
                VStack(spacing: gap) {
                    ForEach(0..<7, id: \.self) { row in
                        Text(dayLabels[row])
                            .font(.system(size: 8.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 12, height: cellSize)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: gap) {
                        ForEach(0..<info.weeks.count, id: \.self) { w in
                            VStack(spacing: gap) {
                                ForEach(info.weeks[w]) { cell in
                                    let lv = level(for: cell.tokens, cuts: info.cuts)
                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                        .fill(cellColor(level: lv, isFuture: cell.isFuture))
                                        .frame(width: cellSize, height: cellSize)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                                .strokeBorder(
                                                    hoveredDay?.key == cell.key ? Color.primary.opacity(0.7) : Color.clear,
                                                    lineWidth: 1
                                                )
                                        )
                                        .onHover { inside in
                                            if !cell.isFuture {
                                                hoveredDay = inside ? cell : (hoveredDay?.key == cell.key ? nil : hoveredDay)
                                            }
                                        }
                                }
                            }
                        }
                    }
                }
            }

            // DayFacts summary bar
            HStack(spacing: compact ? 10 : 18) {
                factPill(title: "活跃", value: "\(info.activeDays) 天")
                factPill(title: "连续", value: "\(info.streak) 天")
                factPill(title: "日均", value: Formatters.formatTokens(info.avgTokens))
                if let peak = info.peakDay {
                    factPill(title: "峰值", value: "\(Formatters.shortDateFormatter.string(from: peak.date)) \(Formatters.formatTokens(peak.tokens))")
                }
                Spacer()
            }
        }
    }

    private var legendView: some View {
        HStack(spacing: 3) {
            Text("少").font(.system(size: 9)).foregroundStyle(.secondary)
            ForEach(0...4, id: \.self) { lv in
                RoundedRectangle(cornerRadius: 2)
                    .fill(cellColor(level: lv, isFuture: false))
                    .frame(width: 8, height: 8)
            }
            Text("多").font(.system(size: 9)).foregroundStyle(.secondary)
        }
    }

    private func factPill(title: String, value: String) -> some View {
        HStack(spacing: 3) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
        }
    }
}

// MARK: - 7×24 Weekday × Hour Activity Heatmap

struct HourlyActivityHeatmapView: View {
    let heatmap: StatisticsHeatmap
    let accentColor: Color
    let compact: Bool

    @State private var hoveredCell: (day: Int, hour: Int, tokens: Int64)?

    private let weekdayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    private func fillColor(intensity: Double) -> Color {
        if intensity <= 0.001 { return Color.primary.opacity(0.06) }
        if intensity < 0.25 { return accentColor.opacity(0.28) }
        if intensity < 0.50 { return accentColor.opacity(0.52) }
        if intensity < 0.75 { return accentColor.opacity(0.76) }
        return accentColor.opacity(0.98)
    }

    var body: some View {
        let cellH: CGFloat = compact ? 10 : 14
        let gap: CGFloat = 2

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("7×24 时段热力图")
                    .font(.system(size: compact ? 11.5 : 13, weight: .semibold))
                Spacer()
                if let h = hoveredCell {
                    Text("\(weekdayNames[h.day]) \(String(format: "%02d:00", h.hour)) · \(Formatters.formatTokens(h.tokens))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(accentColor)
                } else {
                    Text("00:00 — 23:00 本地时段")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: gap) {
                ForEach(0..<min(7, heatmap.intensity.count), id: \.self) { day in
                    HStack(spacing: gap) {
                        Text(compact ? String(weekdayNames[day].suffix(1)) : weekdayNames[day])
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .frame(width: compact ? 14 : 24, alignment: .leading)

                        ForEach(0..<min(24, heatmap.intensity[day].count), id: \.self) { hour in
                            let val = heatmap.intensity[day][hour]
                            let tok = (day < heatmap.tokens.count && hour < heatmap.tokens[day].count)
                                ? heatmap.tokens[day][hour] : 0
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(fillColor(intensity: val))
                                .frame(maxWidth: .infinity, minHeight: cellH, maxHeight: cellH)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                        .strokeBorder(
                                            hoveredCell?.day == day && hoveredCell?.hour == hour
                                                ? Color.primary.opacity(0.75) : Color.clear,
                                            lineWidth: 1
                                        )
                                )
                                .onHover { inside in
                                    hoveredCell = inside ? (day, hour, tok) : (hoveredCell?.day == day && hoveredCell?.hour == hour ? nil : hoveredCell)
                                }
                        }
                    }
                }
            }

            // Hour tick labels
            HStack {
                Spacer().frame(width: compact ? 16 : 26)
                Text("0h").font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary)
                Spacer()
                Text("6h").font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary)
                Spacer()
                Text("12h").font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary)
                Spacer()
                Text("18h").font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary)
                Spacer()
                Text("23h").font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary)
            }
        }
    }
}
