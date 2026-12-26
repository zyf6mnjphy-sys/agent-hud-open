// swiftc -parse-as-library swift-ui/Sources/{Models,QuotaChartModel}.swift swift-ui/Tests/QuotaChartTests.swift -o /tmp/HUDQuotaTests
import SwiftUI

@main
struct QuotaChartTests {
    static func main() throws {
        // Demo accounts omit the flag. Decoding must still deliver the quota rows.
        let snapshot = try JSONDecoder().decode(SnapshotResponse.self, from: Data("""
        {"accounts":[{"id":"a","provider":"claude"},{"id":"b","provider":"claude","stale":true}],
         "quotas":[{"id":"a:5h","vendor":"claude","name":"5h","status":"normal","usedPercent":24}]}
        """.utf8))
        precondition(snapshot.accounts?.first?.stale == nil && snapshot.accounts?.last?.stale == true)
        precondition(snapshot.quotas?.first?.usedPercent == 24)

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ms(_ offset: Double) -> Double { (now.timeIntervalSince1970 + offset) * 1000 }
        func window(_ id: String, stale: Bool = false, reset: Date? = nil, color: Color = .orange) -> QuotaChartModel.Window {
            let quota = QuotaItem(id: id, source: nil, accountId: nil, vendor: "claude", name: "5h",
                                  shortLabel: nil, allModels: nil, windowDurationSeconds: 18000, usedPercent: 24,
                                  resetAt: reset.map(Formatters.formatISO), status: stale ? "stale" : "normal",
                                  account: nil, observedAt: nil, metrics: nil)
            return .init(quota: quota, label: quota.displayLabel, color: color)
        }
        func history(_ id: String, _ segments: [[[Double]]], resets: [Double] = []) -> QuotaHistoryWindow {
            QuotaHistoryWindow(id: id, vendor: "claude", name: "5h", shortLabel: nil, windowDurationSeconds: 18000,
                               resetAt: nil, segments: segments, resets: resets)
        }
        func chart(_ windows: [QuotaChartModel.Window], _ records: [QuotaHistoryWindow] = [],
                   remaining: Bool = false) -> QuotaChartModel {
            let history = QuotaHistoryResponse(kind: nil, generatedAt: nil, from: nil, to: nil, windows: records)
            return QuotaChartModel(windows: windows, history: history, range: .day, showRemaining: remaining, now: now)
        }

        let stale = window("a", stale: true)
        let empty = chart([stale, window("b", reset: now)])
        precondition(empty.points.isEmpty && empty.legend.isEmpty)
        let live = chart([window("a")], remaining: true)
        precondition(live.points.count == 1 && live.points[0].showsMarker)
        precondition(live.points[0].date == now && live.points[0].value == 76 && live.yMax == 100)

        let records = history("a", [
            [[ms(-90_000), 35], [ms(-600), 40]],
            [[ms(-300), 5], [ms(-200), 10]]
        ], resets: [ms(-300)])
        let old = chart([stale], [records])
        precondition(old.points.map(\.value) == [40, 5, 10] && old.legend.first?.latest == 10)
        precondition(old.points.map(\.showsMarker) == [true, false, false])
        precondition(old.points[0].seriesKey != old.points[1].seriesKey && old.yMax == 60)

        let other = history("b", [[[ms(-500), 70]]], resets: [ms(-300)])
        let both = chart([window("a"), window("b", color: .green)], [other, records])
        precondition(both.points.map(\.value) == [40, 5, 10, 24, 70, 24])
        precondition(both.points[2].seriesKey == both.points[3].seriesKey)
        precondition(both.points[4].seriesKey != both.points[5].seriesKey)
        precondition(both.legend.map(\.color) == [.orange, .green] && both.resets.count == 1)
        precondition(Set(both.points.map(\.id)).count == both.points.count)
        precondition(chart([stale], [other]).points.isEmpty)

        print("SwiftHUD quota chart tests passed.")
    }
}
