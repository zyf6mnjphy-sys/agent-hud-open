import SwiftUI

/// Shared by the provider popover and the statistics overview.
struct QuotaChartModel {
    struct Window {
        let quota: QuotaItem
        let label: String
        let color: Color
    }

    struct Point: Identifiable {
        let id: String
        let seriesKey: String
        let color: Color
        let date: Date
        let value: Double
        var showsMarker: Bool
    }

    let points: [Point]
    let resets: [Date]
    let legend: [(label: String, color: Color, latest: Double)]
    let yMax: Double
    let xStart: Date
    let xEnd: Date

    init(windows: [Window], history: QuotaHistoryResponse?, range: QuotaChartRange,
         showRemaining: Bool, now: Date = Date()) {
        xStart = now.addingTimeInterval(-range.durationSeconds)
        xEnd = now
        let interval = xStart...now
        var points: [Point] = []
        var resets = Set<Date>()
        var legend: [(String, Color, Double)] = []

        for window in windows {
            let quota = window.quota
            // Accounts can share a label such as "5h", but not a window ID.
            let recorded = history?.windows.first { $0.id == quota.id }
            let first = points.count
            let segments = recorded?.segments ?? []
            for (index, segment) in segments.enumerated() {
                let key = "\(quota.id)#\(index)"
                let start = points.count
                for (i, pair) in segment.enumerated() where pair.count >= 2 {
                    let date = Date(timeIntervalSince1970: pair[0] / 1000)
                    guard interval.contains(date) else { continue }
                    let used = min(max(pair[1], 0), 100)
                    points.append(Point(id: "\(key)#\(i)", seriesKey: key, color: window.color,
                                        date: date, value: showRemaining ? 100 - used : used, showsMarker: false))
                }
                // A LineMark cannot draw a segment with only one visible sample.
                if points.count == start + 1 { points[start].showsMarker = true }
            }
            let boundaries = (recorded?.resets ?? []).map { Date(timeIntervalSince1970: $0 / 1000) }
            resets.formUnion(boundaries.filter(interval.contains))

            // An expired reading is history, never a sample at the right edge.
            let expired = (Formatters.parseISO(quota.resetAt) ?? .distantFuture) <= now
            if quota.usedPercent != nil, !quota.isStale, !expired {
                var key = "\(quota.id)#\(max(0, segments.count - 1))"
                if points.count > first, let last = points.last,
                   boundaries.contains(where: { $0 > last.date && $0 <= now }) ||
                   (Formatters.parseISO(recorded?.resetAt) ?? .distantFuture) <= now {
                    // The snapshot can enter a new cycle before history is fetched again.
                    key = "\(quota.id)#live"
                }
                points.append(Point(id: "\(quota.id)#live", seriesKey: key, color: window.color,
                                    date: now, value: showRemaining ? quota.remainingPercent : quota.clampedUsedPercent,
                                    showsMarker: true))
            }
            if points.count > first, let last = points.last {
                legend.append((window.label, window.color, last.value))
            }
        }

        self.points = points
        self.resets = resets.sorted()
        self.legend = legend
        let peak = points.map(\.value).max() ?? 0
        yMax = showRemaining ? 100 : (peak <= 25 ? 30 : (peak <= 50 ? 60 : 100))
    }
}
