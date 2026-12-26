import Foundation
import SwiftUI

// MARK: - Snapshot Models

struct SnapshotResponse: Decodable {
    let unchanged: Bool?
    let schemaVersion: Int?
    let generatedAt: String?
    let statisticsRevision: Int?
    let indexing: IndexingStatus?
    let mode: String?
    let totals: TokenTotals?
    let quotas: [QuotaItem]?
    let accounts: [AccountItem]?
    let sessions: [SessionItem]?
    let providers: [ProviderItem]?
    let settings: AppSettingsModel?
    let billing: [BillingItem]?
}

struct IndexingStatus: Decodable {
    let complete: Bool
    let pending: Int
    let kind: String?
    let bytesDone: Int64?
    let bytesTotal: Int64?
}

struct TokenTotals: Decodable {
    let input: Int64
    let output: Int64
    let cacheRead: Int64
    let cacheWrite: Int64
    let reasoning: Int64
    let total: Int64
    let usd: Double?
    let cny: Double?
}

struct QuotaItem: Decodable, Identifiable {
    let id: String
    let source: String?
    let accountId: String?
    let vendor: String
    let name: String
    let shortLabel: String?
    let allModels: Bool?
    let windowDurationSeconds: Int?
    let usedPercent: Double?
    let resetAt: String?
    let status: String
    let account: String?
    let observedAt: String?
    let metrics: QuotaMetrics?

    var displayLabel: String {
        if let short = shortLabel, !short.isEmpty { return short }
        return name
    }

    var compactWindowTag: String {
        let lower = displayLabel.lowercased()
        if lower.contains("gemini") && lower.contains("5h") { return "G5h" }
        if lower.contains("gemini") && (lower.contains("7d") || lower.contains("week")) { return "G7d" }
        if lower.contains("3rd") && lower.contains("5h") { return "3P5h" }
        if lower.contains("3rd") && (lower.contains("7d") || lower.contains("week")) { return "3P7d" }
        if lower.contains("5h") || lower.contains("5-hour") || windowDurationSeconds == 18000 { return "5h" }
        if lower.contains("7d") || lower.contains("week") || windowDurationSeconds == 604800 { return "7d" }
        return String(displayLabel.prefix(6))
    }

    var clampedUsedPercent: Double {
        min(max(usedPercent ?? 0, 0), 100)
    }

    var remainingPercent: Double {
        max(0, 100 - clampedUsedPercent)
    }

    var isStale: Bool { status == "stale" }
}

struct QuotaMetrics: Decodable {
    let burnRatePctPerHour: Double?
    let tokensPerHour: Double?
    let outlook: QuotaOutlook?
    let budget: QuotaBudget?
}

struct QuotaOutlook: Decodable {
    let kind: String
    let ratePctPerHour: Double?
    let exhaustsAt: String?
    let beforeReset: Bool?
    let projectedUsedPercent: Double?
}

struct QuotaBudget: Decodable {
    let expectedUsedPercent: Double
    let paceDelta: Double
    let status: String
}

struct AccountItem: Decodable, Identifiable {
    let id: String
    let provider: String
    let label: String?
    let plan: String?
    let planLabel: String?
    let name: String?
    let checkedAt: String?
    let stale: Bool?
    let warning: String?
    let notice: String?
    let current: Bool?
    let resetCredits: ResetCredits?
}

struct ResetCredits: Decodable {
    let availableCount: Int
    let credits: [ResetCreditItem]?
}

struct ResetCreditItem: Decodable, Identifiable {
    let id: String
    let expiresAt: String?
}

struct ProviderItem: Decodable, Identifiable {
    let id: String
    let name: String
    let detected: Bool
    let enabled: Bool
    let notice: String?
    let sessions: Int
    let recent: ProviderRecent?
    let accountStatus: ProviderAccountStatus?
}

struct ProviderRecent: Decodable {
    let tokens: Int64
    let costs: [String: Double]
    let unpricedTokens: Int64
}

struct ProviderAccountStatus: Decodable {
    let status: String
    let checkedAt: String?
    let notice: String?
    let failure: String?
}

struct SessionItem: Decodable, Identifiable {
    let id: String
    let provider: String?
    let source: String?
    let title: String?
    let state: String?
    let model: String?
    let updatedAt: String?

    var effectiveProvider: String {
        provider ?? source ?? "unknown"
    }

    var isRunning: Bool {
        state == "running" || state == "waiting"
    }
}

struct BillingItem: Decodable, Identifiable {
    let id: String
    let vendor: String
    let label: String
    let amount: Double
    let currency: String
    let level: String?
}

struct AppSettingsModel: Decodable {
    let hudVisible: Bool?
    let quotaDisplay: String?
    let launchAtLogin: Bool?
    let showMenuBarIcon: Bool?
    let liveStatus: Bool?
    let appearance: String?
}

// MARK: - Statistics & Heatmap Models

struct StatisticsResponse: Decodable {
    let kind: String?
    let dataRevision: Int?
    let generatedAt: String?
    let metadataSessionCount: Int?
    let sessionCount: Int?
    let totals: StatisticsTotal
    let buckets: [StatisticsBucket]
    let providers: [StatisticsProvider]
    let models: [StatisticsModel]
    let available: StatisticsAvailable?
    let coverage: StatisticsCoverage?
    let recent: [StatisticsPeriod]?
    let heatmap: StatisticsHeatmap?
}

struct StatisticsPeriod: Decodable, Identifiable {
    let id: String // "today" | "7d" | "30d"
    let from: String
    let to: String
    let totals: StatisticsTotal
    let models: [StatisticsModel]?
}

struct StatisticsHeatmap: Decodable {
    let from: String
    let to: String
    let tokens: [[Int64]]      // 7 (Mon..Sun) x 24 (0..23)
    let intensity: [[Double]]  // 7 x 24 normalized 0..1
}

struct StatisticsTokens: Decodable {
    let cacheWrite: Int64
    let input: Int64
    let reasoning: Int64
    let output: Int64
    let cacheRead: Int64
}

struct StatisticsCost: Decodable {
    let amounts: [String: Double]
    let pricedTokens: Int64
    let unpricedTokens: Int64
}

struct StatisticsTotal: Decodable {
    let tokens: StatisticsTokens
    let selectedTokens: Int64
    let cost: StatisticsCost?

    var usdCost: Double {
        cost?.amounts["USD"] ?? 0
    }

    /// True token cache hit rate = cacheRead / (input + cacheRead), distinct from `cacheReadShare` (which is cost share).
    var tokenCacheHitRate: Double? {
        let totalInput = tokens.input + tokens.cacheRead
        guard totalInput > 0 else { return nil }
        return Double(tokens.cacheRead) / Double(totalInput)
    }
}

struct StatisticsBucket: Decodable, Identifiable {
    var id: String { timestamp }
    let timestamp: String
    let selectedTokens: Int64
    let sessions: Int?
    let costUSD: Double?
}

struct StatisticsProvider: Decodable, Identifiable {
    let id: String
    let name: String
    let selectedTokens: Int64
    let tokens: StatisticsTokens
    let cost: StatisticsCost?
    let cacheReadShare: Double?
    let sessionCount: Int?
    let series: [Int64]?
    let models: [StatisticsModel]

    var usdCost: Double {
        cost?.amounts["USD"] ?? 0
    }

    /// True token cache hit rate = cacheRead / (input + cacheRead), distinct from `cacheReadShare` (which is cost share).
    var tokenCacheHitRate: Double? {
        let totalInput = tokens.input + tokens.cacheRead
        guard totalInput > 0 else { return nil }
        return Double(tokens.cacheRead) / Double(totalInput)
    }
}

struct StatisticsModel: Decodable, Identifiable {
    let id: String
    let provider: String
    let name: String
    let selectedTokens: Int64
    let tokens: StatisticsTokens
    let cost: StatisticsCost?

    var usdCost: Double {
        cost?.amounts["USD"] ?? 0
    }

    /// True token cache hit rate = cacheRead / (input + cacheRead), distinct from `cacheReadShare` (which is cost share).
    var tokenCacheHitRate: Double? {
        let totalInput = tokens.input + tokens.cacheRead
        guard totalInput > 0 else { return nil }
        return Double(tokens.cacheRead) / Double(totalInput)
    }
}

struct StatisticsAvailable: Decodable {
    let providers: [StatisticsNamedId]
}

struct StatisticsNamedId: Decodable, Identifiable {
    let id: String
    let name: String
}

struct StatisticsCoverage: Decodable {
    let state: String
    let notice: String?
    let dailyAggregates: Bool?
}

// MARK: - Quota History (Real-Time Line Chart)

struct QuotaHistoryResponse: Decodable {
    let kind: String?
    let generatedAt: String?
    let from: String?
    let to: String?
    let windows: [QuotaHistoryWindow]
}

struct QuotaHistoryWindow: Decodable, Identifiable {
    let id: String
    let vendor: String
    let name: String
    let shortLabel: String?
    let windowDurationSeconds: Int?
    let resetAt: String?
    let segments: [[[Double]]]
    let resets: [Double]?

    var displayLabel: String {
        if let s = shortLabel, !s.isEmpty { return s }
        return name
    }
}

enum QuotaChartRange: String, CaseIterable, Identifiable {
    case sixHours = "6h"
    case day = "24h"
    case week = "7d"

    var id: String { rawValue }

    var durationSeconds: TimeInterval {
        switch self {
        case .sixHours: return 6 * 3600
        case .day: return 24 * 3600
        case .week: return 7 * 86400
        }
    }
}

// MARK: - Formatting & Provider Theme Helpers

enum StatsRange: String, CaseIterable, Identifiable {
    case today = "今天"
    case week = "近 7 天"
    case month = "近 30 天"
    case quarter = "近 90 天"
    case year = "近一年"

    var id: String { rawValue }

    var bucketMinutes: Int {
        switch self {
        case .today: return 60
        default: return 1440
        }
    }

    func start(using clock: StatisticsClock) -> Date {
        switch self {
        case .today: return clock.dayStart
        case .week: return clock.now.addingTimeInterval(-7 * 86400)
        case .month: return clock.now.addingTimeInterval(-30 * 86400)
        case .quarter: return clock.now.addingTimeInterval(-90 * 86400)
        case .year: return clock.now.addingTimeInterval(-364 * 86400)
        }
    }
}

struct StatisticsClock {
    let now: Date
    let calendar: Calendar

    init(now: Date = Date(), calendar: Calendar = .current) {
        // The ISO formatter rounds fractional seconds. Floor to the ledger's
        // precision so the last fraction of a millisecond stays on its day.
        let milliseconds = (now.timeIntervalSinceReferenceDate * 1000).rounded(.down)
        self.now = Date(timeIntervalSinceReferenceDate: milliseconds / 1000)
        self.calendar = calendar
    }

    var dayStart: Date { calendar.startOfDay(for: now) }

    func isSameDay(as other: StatisticsClock) -> Bool {
        calendar.timeZone == other.calendar.timeZone && dayStart == other.dayStart
    }

    func daysAgo(_ days: Int) -> Date {
        calendar.date(byAdding: .day, value: -days, to: now) ?? now.addingTimeInterval(-Double(days) * 86400)
    }
}

struct StatisticsSelection: Equatable {
    var range: StatsRange = .quarter
    var provider: String? = nil
}

struct OverviewStatistics {
    let selection: StatisticsSelection
    let includesCacheTokens: Bool
    let clock: StatisticsClock
    let statistics: StatisticsResponse
    let calendar: StatisticsResponse
}

enum Formatters {
    static let isoWithFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static let localDayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = .autoupdatingCurrent
        return f
    }()

    static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd"
        f.timeZone = .autoupdatingCurrent
        return f
    }()

    static let hourMinute24Formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        f.timeZone = .current
        return f
    }()

    static let hour24Formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:00"
        f.timeZone = .autoupdatingCurrent
        return f
    }()

    static func hourMinute24(_ date: Date) -> String {
        hourMinute24Formatter.string(from: date)
    }

    static func hour24(_ date: Date) -> String {
        hour24Formatter.string(from: date)
    }

    static func parseISO(_ str: String?) -> Date? {
        guard let str, !str.isEmpty else { return nil }
        return isoWithFrac.date(from: str) ?? isoPlain.date(from: str)
    }

    static func formatISO(_ date: Date) -> String {
        isoPlain.string(from: date)
    }

    static func dayKey(_ date: Date) -> String {
        localDayKeyFormatter.string(from: date)
    }

    static func formatTokens(_ n: Int64) -> String {
        let d = Double(n)
        if d >= 1_000_000_000 { return String(format: "%.2fB", d / 1_000_000_000) }
        if d >= 1_000_000 { return String(format: "%.2fM", d / 1_000_000) }
        if d >= 1_000 { return String(format: "%.1fK", d / 1_000) }
        return "\(n)"
    }

    static func formatUSD(_ amount: Double) -> String {
        if amount == 0 { return "$0.00" }
        if amount < 0.01 { return String(format: "$%.4f", amount) }
        return String(format: "$%.2f", amount)
    }

    static func resetCountdown(_ resetAt: String?, now: Date = Date()) -> String {
        guard let date = parseISO(resetAt) else { return "—" }
        let diff = Int(date.timeIntervalSince(now))
        if diff <= 0 { return "等待更新" }
        let days = diff / 86400
        let hours = (diff % 86400) / 3600
        let mins = (diff % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        return "\(max(1, mins))m"
    }

    static func relativeTime(_ iso: String?, now: Date = Date()) -> String {
        guard let date = parseISO(iso) else { return "—" }
        let diff = Int(now.timeIntervalSince(date))
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(diff / 60) 分钟前" }
        if diff < 86400 { return "\(diff / 3600) 小时前" }
        return "\(diff / 86400) 天前"
    }
}

enum ProviderStyle {
    static func quotaWindowColors(accent: Color) -> [Color] {
        [
            accent,
            Color(red: 0.22, green: 0.78, blue: 0.54),
            Color(red: 0.96, green: 0.66, blue: 0.18),
            Color(red: 0.68, green: 0.48, blue: 0.96)
        ]
    }

    static func displayName(for vendor: String) -> String {
        switch vendor.lowercased() {
        case "claude": return "Claude"
        case "codex": return "Codex"
        case "antigravity": return "Antigravity"
        case "cursor": return "Cursor"
        case "deepseek": return "DeepSeek"
        case "copilot": return "Copilot"
        default: return vendor.capitalized
        }
    }

    static func menuBarLabel(for vendor: String) -> String {
        switch vendor.lowercased() {
        case "claude": return "CLAUDE"
        case "codex": return "CODEX"
        case "antigravity": return "AG"
        case "cursor": return "CURSOR"
        case "deepseek": return "DS"
        default: return String(vendor.prefix(5)).uppercased()
        }
    }

    static func shortTag(for vendor: String) -> String {
        switch vendor.lowercased() {
        case "claude": return "CL"
        case "codex": return "CX"
        case "antigravity": return "AG"
        case "cursor": return "CR"
        case "deepseek": return "DS"
        default: return String(vendor.prefix(2)).uppercased()
        }
    }

    static func accentNSColor(for vendor: String) -> NSColor {
        switch vendor.lowercased() {
        case "claude": return NSColor(srgbRed: 0.90, green: 0.49, blue: 0.30, alpha: 1)
        case "codex": return NSColor(srgbRed: 0.16, green: 0.76, blue: 0.54, alpha: 1)
        case "antigravity": return NSColor(srgbRed: 0.40, green: 0.54, blue: 0.98, alpha: 1)
        case "cursor": return NSColor(srgbRed: 0.65, green: 0.52, blue: 0.96, alpha: 1)
        case "deepseek": return NSColor(srgbRed: 0.28, green: 0.52, blue: 0.95, alpha: 1)
        default: return NSColor.controlAccentColor
        }
    }

    static func accentColor(for vendor: String) -> Color {
        Color(nsColor: accentNSColor(for: vendor))
    }

    static func quotaNSColor(usedPercent: Double, status: String) -> NSColor {
        if status == "stale" { return NSColor.secondaryLabelColor }
        if status == "critical" || usedPercent >= 90 { return NSColor(srgbRed: 0.95, green: 0.30, blue: 0.32, alpha: 1) }
        if status == "warning" || usedPercent >= 75 { return NSColor(srgbRed: 0.96, green: 0.66, blue: 0.18, alpha: 1) }
        return NSColor(srgbRed: 0.20, green: 0.78, blue: 0.48, alpha: 1)
    }

    static func quotaBarColor(usedPercent: Double, status: String) -> Color {
        Color(nsColor: quotaNSColor(usedPercent: usedPercent, status: status))
    }

    static let sortOrder: [String: Int] = [
        "claude": 0,
        "codex": 1,
        "antigravity": 2,
        "cursor": 3,
        "deepseek": 4
    ]

    static func rank(_ vendor: String) -> Int {
        sortOrder[vendor.lowercased()] ?? 99
    }
}
