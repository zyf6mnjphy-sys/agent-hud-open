import Foundation
import AppKit

final class EngineStore: ObservableObject {
    @Published var snapshot: SnapshotResponse?
    @Published private(set) var overviewStatistics: OverviewStatistics?
    @Published var providerStats: [String: StatisticsResponse] = [:]
    @Published var quotaHistory: QuotaHistoryResponse?
    @Published var quotaChartRange: QuotaChartRange = .day
    @Published var loadingProviderStats: Set<String> = []
    @Published var isRefreshing: Bool = false
    @Published var isLoadingStats: Bool = false
    @Published var engineStatus: String = "正在启动引擎…"
    @Published var lastError: String?
    @Published var enginePID: Int32 = 0
    @Published private(set) var statsSelection = StatisticsSelection()

    var visibleOverviewStatistics: OverviewStatistics? {
        guard let overviewStatistics,
              overviewStatistics.selection == statsSelection,
              overviewStatistics.includesCacheTokens == includeCacheTokens,
              overviewStatistics.clock.isSameDay(as: StatisticsClock()) else { return nil }
        return overviewStatistics
    }

    // Local preferences persisted in UserDefaults
    // XStats modular menu bar is primary; floating HUD overlay defaults to OFF
    @Published var hudVisible: Bool {
        didSet {
            UserDefaults.standard.set(hudVisible, forKey: "hudVisible_v2")
            onHUDVisibilityChanged?(hudVisible)
        }
    }
    @Published var showRemaining: Bool {
        didSet {
            UserDefaults.standard.set(showRemaining, forKey: "showRemaining")
            onMenuBarNeedsRedraw?()
        }
    }
    @Published var compactHUD: Bool {
        didSet {
            UserDefaults.standard.set(compactHUD, forKey: "compactHUD")
            onMenuBarNeedsRedraw?()
        }
    }
    @Published var hudOpacity: Double {
        didSet { UserDefaults.standard.set(hudOpacity, forKey: "hudOpacity") }
    }
    @Published private(set) var launchAtLogin: Bool
    @Published var includeCacheTokens: Bool {
        didSet {
            UserDefaults.standard.set(includeCacheTokens, forKey: "includeCacheTokens_v1")
            providerStatsRevision.removeAll()
            let clock = StatisticsClock()
            refreshRequestedStatistics(clock: clock)
            prefetchAllProviderStats(clock: clock)
        }
    }

    var onHUDVisibilityChanged: ((Bool) -> Void)?
    var onSnapshotUpdated: ((SnapshotResponse) -> Void)?
    var onMenuBarNeedsRedraw: (() -> Void)?

    private let rpcQueue = DispatchQueue(label: "local.personal.agentquota.engine.rpc", qos: .utility)
    private var process: Process?
    private var stdinHandle: FileHandle?
    private var stdoutHandle: FileHandle?
    private var stdoutBuffer = Data()
    private var nextId: Int = 1
    private var pollTimer: Timer?
    private var currentPollInterval: TimeInterval = 3.0
    private var isStopping = false
    private var syncedSettingsOnce = false
    private var lastPrefetchedStatsRevision: Int = -1
    private var lastPrefetchTime: Date = .distantPast
    private var lastQuotaHistoryFetch: Date = .distantPast
    private var providerStatsRevision: [String: Int] = [:]
    private var providerStatsFetchedAt: [String: Date] = [:]
    private var providerRequests: [String: UUID] = [:]
    private var overviewRequest: UUID?
    private var statisticsDay = StatisticsClock()
    private var wasCatchingUp: Bool = false

    private var activeTokenKinds: [String] {
        includeCacheTokens
            ? ["input", "output", "reasoning", "cacheWrite", "cacheRead"]
            : ["input", "output", "reasoning", "cacheWrite"]
    }

    static let bundleId = "local.personal.agentquota"
    static var dataDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/\(bundleId)", isDirectory: true)
    }

    static var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(bundleId).plist")
    }

    init() {
        let ud = UserDefaults.standard
        self.hudVisible = ud.object(forKey: "hudVisible_v2") as? Bool ?? false
        self.showRemaining = ud.object(forKey: "showRemaining") as? Bool ?? false
        self.compactHUD = ud.object(forKey: "compactHUD") as? Bool ?? false
        self.hudOpacity = ud.object(forKey: "hudOpacity") as? Double ?? 0.92
        self.launchAtLogin = FileManager.default.fileExists(atPath: Self.launchAgentURL.path)
        self.includeCacheTokens = ud.object(forKey: "includeCacheTokens_v1") as? Bool ?? true
    }

    func start() {
        isStopping = false
        rpcQueue.async { [weak self] in
            self?.spawnEngineIfNeeded()
            self?.fetchSnapshotSync(changesOnly: false)
        }
        DispatchQueue.main.async { [weak self] in
            self?.schedulePollTimer(interval: 2.0)
        }
    }

    private func schedulePollTimer(interval: TimeInterval) {
        guard !isStopping else { return }
        if pollTimer != nil && abs(currentPollInterval - interval) < 0.1 { return }
        currentPollInterval = interval
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.pollIncrementalSnapshot()
        }
        pollTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        isStopping = true
        DispatchQueue.main.async { [weak self] in
            self?.pollTimer?.invalidate()
            self?.pollTimer = nil
        }
        rpcQueue.sync {
            terminateProcess()
        }
    }

    private func engineExecutablePath() -> String? {
        if let bundled = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("agent-hud-engine"),
           FileManager.default.isExecutableFile(atPath: bundled.path) {
            return bundled.path
        }
        return nil
    }

    private func spawnEngineIfNeeded() {
        if let proc = process, proc.isRunning { return }
        terminateProcess()

        guard let execPath = engineExecutablePath() else {
            DispatchQueue.main.async {
                self.engineStatus = "未找到 agent-hud-engine"
                self.lastError = "未在应用包中找到内置引擎"
            }
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: execPath)
        var env = ProcessInfo.processInfo.environment
        env["AGENTHUD_DATA_DIR"] = Self.dataDirectoryURL.path
        let basePath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        if !basePath.contains("/opt/homebrew/bin") {
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + basePath
        }
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        errPipe.fileHandleForReading.readabilityHandler = { handle in
            _ = handle.availableData
        }

        do {
            try proc.run()
            self.process = proc
            self.stdinHandle = inPipe.fileHandleForWriting
            self.stdoutHandle = outPipe.fileHandleForReading
            self.stdoutBuffer = Data()
            let pid = proc.processIdentifier
            DispatchQueue.main.async {
                self.enginePID = pid
                self.engineStatus = "运行中 (PID \(pid))"
                self.lastError = nil
            }
        } catch {
            DispatchQueue.main.async {
                self.engineStatus = "引擎启动失败"
                self.lastError = error.localizedDescription
            }
        }
    }

    private func terminateProcess() {
        try? stdinHandle?.close()
        stdinHandle = nil
        stdoutHandle = nil
        stdoutBuffer = Data()
        if let proc = process {
            if proc.isRunning {
                proc.terminate()
                proc.waitUntilExit()
            }
            process = nil
        }
        DispatchQueue.main.async { self.enginePID = 0 }
    }

    private func sendRPCSync(method: String, params: [String: Any] = [:]) -> Data? {
        spawnEngineIfNeeded()
        guard let inHandle = stdinHandle, let outHandle = stdoutHandle, let proc = process, proc.isRunning else {
            return nil
        }

        let reqId = nextId
        nextId += 1
        let payload: [String: Any] = ["id": reqId, "method": method, "params": params]
        guard var data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        data.append(0x0A)

        do {
            try inHandle.write(contentsOf: data)
        } catch {
            terminateProcess()
            return nil
        }

        while true {
            if let nlRange = stdoutBuffer.range(of: Data([0x0A])) {
                let lineData = stdoutBuffer.subdata(in: 0..<nlRange.lowerBound)
                stdoutBuffer.removeSubrange(0..<nlRange.upperBound)
                return lineData
            }
            let chunk = outHandle.availableData
            if chunk.isEmpty {
                if !isStopping {
                    terminateProcess()
                    DispatchQueue.main.async {
                        self.engineStatus = "引擎已断开，等待重试"
                    }
                }
                return nil
            }
            stdoutBuffer.append(chunk)
        }
    }

    private func unwrapResult(from lineData: Data) -> (Data?, String?) {
        guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
            return (nil, "引擎返回了无效 JSON")
        }
        if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String {
            return (nil, msg)
        }
        guard let result = obj["result"] else {
            return (nil, "缺少 result 字段")
        }
        guard let resultData = try? JSONSerialization.data(withJSONObject: result) else {
            return (nil, "序列化 result 失败")
        }
        return (resultData, nil)
    }

    private func fetchSnapshotSync(changesOnly: Bool) {
        let params: [String: Any] = changesOnly ? ["changesOnly": true] : [:]
        guard let line = sendRPCSync(method: "snapshot", params: params) else { return }
        let (resultData, errMsg) = unwrapResult(from: line)
        if let errMsg {
            DispatchQueue.main.async { self.lastError = errMsg }
            return
        }
        guard let resultData else { return }
        do {
            let decoded = try JSONDecoder().decode(SnapshotResponse.self, from: resultData)
            if decoded.unchanged == true { return }
            DispatchQueue.main.async {
                self.snapshot = decoded
                self.lastError = nil
                // Disable standalone Gemini provider in engine if still enabled (no longer supported)
                if decoded.providers?.contains(where: { $0.id.lowercased() == "gemini" && $0.enabled }) == true {
                    self.setProviderEnabled(id: "gemini", enabled: false)
                }
                if !self.syncedSettingsOnce, let s = decoded.settings {
                    self.syncedSettingsOnce = true
                    if let qd = s.quotaDisplay, UserDefaults.standard.object(forKey: "showRemaining") == nil {
                        self.showRemaining = (qd == "remaining")
                    }
                }
                self.onSnapshotUpdated?(decoded)
                // Adapt poll cadence: fast while catching up on startup, calm when idle
                let isCatchingUp = (decoded.indexing?.pending ?? 0) > 0 && decoded.indexing?.kind != nil
                let justFinishedIndexing = self.wasCatchingUp && !isCatchingUp
                self.wasCatchingUp = isCatchingUp
                self.schedulePollTimer(interval: isCatchingUp ? 1.5 : 6.0)

                let rev = decoded.statisticsRevision ?? 0
                let now = Date()
                // Never lock out post-indexing refresh: re-fetch immediately once indexing completes
                // or whenever statisticsRevision advances after a short debounce.
                let shouldPrefetch = justFinishedIndexing
                    || (rev != self.lastPrefetchedStatsRevision && (!isCatchingUp || now.timeIntervalSince(self.lastPrefetchTime) >= 4))
                if shouldPrefetch {
                    self.lastPrefetchedStatsRevision = rev
                    self.lastPrefetchTime = now
                    let clock = StatisticsClock(now: now)
                    self.refreshRequestedStatistics(clock: clock)
                    self.prefetchAllProviderStats(clock: clock)
                }
                if self.quotaHistory == nil || now.timeIntervalSince(self.lastQuotaHistoryFetch) >= 15 {
                    self.lastQuotaHistoryFetch = now
                    self.fetchQuotaHistory(range: self.quotaChartRange)
                }
            }
        } catch {
            DispatchQueue.main.async { self.lastError = "解析快照失败: \(error.localizedDescription)" }
        }
    }

    func prefetchAllProviderStats(clock: StatisticsClock = StatisticsClock()) {
        let vendors = groupedQuotas.map { $0.vendor }
        for v in vendors {
            fetchProviderDetailStats(vendor: v, clock: clock)
        }
    }

    private func refreshRequestedStatistics(clock: StatisticsClock) {
        if overviewRequest != nil {
            fetchStatistics(range: statsSelection.range, provider: statsSelection.provider, clock: clock)
        }
    }

    private func refreshStatisticsDay(clock: StatisticsClock = StatisticsClock()) {
        guard !statisticsDay.isSameDay(as: clock) else { return }
        statisticsDay = clock
        let vendors = Set(groupedQuotas.map(\.vendor)).union(providerStats.keys).union(loadingProviderStats)
        providerStats.removeAll()
        providerStatsRevision.removeAll()
        refreshRequestedStatistics(clock: clock)
        for vendor in vendors {
            fetchProviderDetailStats(vendor: vendor, clock: clock)
        }
    }

    func pollIncrementalSnapshot() {
        refreshStatisticsDay()
        rpcQueue.async { [weak self] in
            self?.fetchSnapshotSync(changesOnly: true)
        }
    }

    func refreshNow() {
        DispatchQueue.main.async { self.isRefreshing = true }
        rpcQueue.async { [weak self] in
            defer { DispatchQueue.main.async { self?.isRefreshing = false } }
            guard let self, let line = self.sendRPCSync(method: "refresh", params: [:]) else { return }
            let (resultData, errMsg) = self.unwrapResult(from: line)
            if let errMsg {
                DispatchQueue.main.async { self.lastError = errMsg }
                return
            }
            guard let resultData, let decoded = try? JSONDecoder().decode(SnapshotResponse.self, from: resultData) else { return }
            DispatchQueue.main.async {
                self.snapshot = decoded
                self.lastError = nil
                self.onSnapshotUpdated?(decoded)
                self.prefetchAllProviderStats()
            }
        }
    }

    func fetchQuotaHistory(range: QuotaChartRange? = nil) {
        let target = range ?? quotaChartRange
        DispatchQueue.main.async {
            self.quotaChartRange = target
        }
        rpcQueue.async { [weak self] in
            guard let self else { return }
            let now = Date()
            let fromDate = now.addingTimeInterval(-target.durationSeconds)
            let params: [String: Any] = [
                "from": Formatters.formatISO(fromDate),
                "to": Formatters.formatISO(now)
            ]
            guard let line = self.sendRPCSync(method: "quota_history", params: params) else { return }
            let (resultData, _) = self.unwrapResult(from: line)
            guard let resultData,
                  let decoded = try? JSONDecoder().decode(QuotaHistoryResponse.self, from: resultData) else { return }
            DispatchQueue.main.async {
                self.quotaHistory = decoded
                self.lastQuotaHistoryFetch = Date()
            }
        }
    }

    func ensureFreshProviderStats(vendor: String) {
        refreshStatisticsDay()
        guard !loadingProviderStats.contains(vendor) else { return }
        let currentRev = snapshot?.statisticsRevision ?? 0
        let fetchedRev = providerStatsRevision[vendor] ?? -1
        let fetchedAt = providerStatsFetchedAt[vendor] ?? .distantPast
        let isPartial = providerStats[vendor]?.coverage?.state == "partial"
        if providerStats[vendor] == nil
            || fetchedRev != currentRev
            || isPartial
            || Date().timeIntervalSince(fetchedAt) >= 8 {
            fetchProviderDetailStats(vendor: vendor)
        }
    }

    func fetchProviderDetailStats(vendor: String, clock: StatisticsClock = StatisticsClock()) {
        let targetRev = snapshot?.statisticsRevision ?? 0
        let tokenKinds = activeTokenKinds
        let request = UUID()
        providerRequests[vendor] = request
        loadingProviderStats.insert(vendor)
        let params = statisticsParameters(
            from: clock.daysAgo(154), clock: clock, bucketMinutes: 1440, provider: vendor
        )
        rpcQueue.async { [weak self] in
            guard let self else { return }
            let (decoded, _) = self.statisticsSync(params: params)
            DispatchQueue.main.async {
                guard self.providerRequests[vendor] == request else { return }
                let current = StatisticsClock()
                self.refreshStatisticsDay(clock: current)
                guard self.providerRequests[vendor] == request else { return }
                self.providerRequests.removeValue(forKey: vendor)
                self.loadingProviderStats.remove(vendor)
                guard clock.isSameDay(as: current) else {
                    return
                }
                guard tokenKinds == self.activeTokenKinds, let decoded else { return }
                self.providerStats[vendor] = decoded
                self.providerStatsRevision[vendor] = targetRev
                self.providerStatsFetchedAt[vendor] = clock.now
            }
        }
    }

    func fetchStatistics(range: StatsRange, provider: String?, clock: StatisticsClock = StatisticsClock()) {
        let selection = StatisticsSelection(range: range, provider: provider)
        let includesCache = includeCacheTokens
        let request = UUID()
        overviewRequest = request
        statsSelection = selection
        isLoadingStats = true
        if range == .today && clock.now == clock.dayStart {
            // The ledger requires a positive interval at millisecond precision.
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(2)) { [weak self] in
                guard let self, self.overviewRequest == request else { return }
                self.fetchStatistics(range: range, provider: provider)
            }
            return
        }
        let params = statisticsParameters(
            from: range.start(using: clock), clock: clock, bucketMinutes: range.bucketMinutes, provider: provider
        )
        let calendarParams = statisticsParameters(
            from: clock.daysAgo(168), clock: clock, bucketMinutes: 1440, provider: provider
        )
        rpcQueue.async { [weak self] in
            guard let self else { return }
            let (stats, statsError) = self.statisticsSync(params: params)
            let (calendar, calendarError) = stats == nil ? (nil, nil) : self.statisticsSync(params: calendarParams)
            DispatchQueue.main.async {
                guard self.overviewRequest == request, self.statsSelection == selection,
                      self.includeCacheTokens == includesCache else { return }
                let current = StatisticsClock()
                self.refreshStatisticsDay(clock: current)
                guard self.overviewRequest == request else { return }
                defer { self.isLoadingStats = false }
                guard clock.isSameDay(as: current) else {
                    return
                }
                guard let stats, let calendar else {
                    self.lastError = statsError ?? calendarError
                    return
                }
                self.overviewStatistics = OverviewStatistics(
                    selection: selection, includesCacheTokens: includesCache, clock: clock,
                    statistics: stats, calendar: calendar
                )
                self.lastError = nil
            }
        }
    }

    private func statisticsParameters(from: Date, clock: StatisticsClock, bucketMinutes: Int, provider: String?) -> [String: Any] {
        var params: [String: Any] = [
            "from": Formatters.isoWithFrac.string(from: from),
            "to": Formatters.isoWithFrac.string(from: clock.now),
            "bucketMinutes": bucketMinutes,
            "timeZone": clock.calendar.timeZone.identifier,
            "tokenKinds": activeTokenKinds,
            "costKinds": "all"
        ]
        if let provider, !provider.isEmpty {
            params["providers"] = [provider]
        }
        return params
    }

    private func statisticsSync(params: [String: Any]) -> (StatisticsResponse?, String?) {
        guard let line = sendRPCSync(method: "statistics", params: params) else {
            return (nil, "统计查询失败")
        }
        let (data, error) = unwrapResult(from: line)
        guard let data else { return (nil, error) }
        do {
            return (try JSONDecoder().decode(StatisticsResponse.self, from: data), nil)
        } catch {
            return (nil, "解析统计失败: \(error.localizedDescription)")
        }
    }

    func setProviderEnabled(id: String, enabled: Bool) {
        rpcQueue.async { [weak self] in
            guard let self, let line = self.sendRPCSync(method: "set_provider", params: ["id": id, "enabled": enabled]) else { return }
            let (resultData, _) = self.unwrapResult(from: line)
            if let resultData, let decoded = try? JSONDecoder().decode(SnapshotResponse.self, from: resultData) {
                DispatchQueue.main.async {
                    self.snapshot = decoded
                    self.onSnapshotUpdated?(decoded)
                }
            }
        }
    }

    func setSetting(key: String, value: Any) {
        rpcQueue.async { [weak self] in
            guard let self, let line = self.sendRPCSync(method: "set_setting", params: ["key": key, "value": value]) else { return }
            let (resultData, _) = self.unwrapResult(from: line)
            if let resultData, let decoded = try? JSONDecoder().decode(SnapshotResponse.self, from: resultData) {
                DispatchQueue.main.async {
                    self.snapshot = decoded
                    self.onSnapshotUpdated?(decoded)
                }
            }
        }
    }

    // MARK: - Grouped Provider Modules

    struct ProviderQuotaGroup: Identifiable {
        let vendor: String
        let displayName: String
        let accountLabel: String?
        let planLabel: String?
        let stale: Bool
        let warning: String?
        let notice: String?
        let quotas: [QuotaItem]
        let resetCredits: ResetCredits?
        let activeSessions: Int
        let recentTokens: Int64
        let recentUSD: Double

        var id: String { vendor }

        var primaryQuota: QuotaItem? {
            // Always pick the window closest to exhaustion (highest usedPercent / lowest remainingPercent).
            // Tie-break: non-stale first, then shortest window duration (e.g. 5h before 7d).
            let withPercent = quotas.filter { $0.usedPercent != nil }
            let candidates = withPercent.isEmpty ? quotas : withPercent
            return candidates.max { a, b in
                let ua = a.clampedUsedPercent
                let ub = b.clampedUsedPercent
                if abs(ua - ub) > 0.05 { return ua < ub }
                if a.isStale != b.isStale { return a.isStale && !b.isStale }
                let da = a.windowDurationSeconds ?? Int.max
                let db = b.windowDurationSeconds ?? Int.max
                return da > db
            }
        }

        var maxUsedPercent: Double {
            quotas.compactMap { $0.usedPercent }.max() ?? 0
        }

        var worstStatus: String {
            if quotas.isEmpty { return "normal" }
            if quotas.allSatisfy({ $0.isStale }) { return "stale" }
            if quotas.contains(where: { $0.status == "critical" }) { return "critical" }
            if quotas.contains(where: { $0.status == "warning" }) { return "warning" }
            return "normal"
        }
    }

    var groupedQuotas: [ProviderQuotaGroup] {
        guard let snap = snapshot else { return [] }
        let providersById = Dictionary(uniqueKeysWithValues: (snap.providers ?? []).map { ($0.id, $0) })
        let enabledProviders = Set((snap.providers ?? []).filter { $0.enabled }.map { $0.id })
        let allQuotas = (snap.quotas ?? []).filter { q in
            q.vendor.lowercased() != "gemini" && (enabledProviders.isEmpty || enabledProviders.contains(q.vendor))
        }
        let accountsById = Dictionary(uniqueKeysWithValues: (snap.accounts ?? []).map { ($0.id, $0) })
        let accountsByProvider = Dictionary(grouping: snap.accounts ?? [], by: { $0.provider })
        let sessionsByProvider = Dictionary(grouping: (snap.sessions ?? []).filter { $0.isRunning }, by: { $0.effectiveProvider })

        let grouped = Dictionary(grouping: allQuotas, by: { $0.vendor })
        let groups: [ProviderQuotaGroup] = grouped.map { vendor, items in
            let firstAccountId = items.compactMap { $0.accountId }.first
            let account = firstAccountId.flatMap { accountsById[$0] } ?? accountsByProvider[vendor]?.first
            let pInfo = providersById[vendor]
            let sortedItems = items.sorted { a, b in
                let da = a.windowDurationSeconds ?? Int.max
                let db = b.windowDurationSeconds ?? Int.max
                if da != db { return da < db }
                return a.displayLabel < b.displayLabel
            }
            return ProviderQuotaGroup(
                vendor: vendor,
                displayName: ProviderStyle.displayName(for: vendor),
                accountLabel: account?.label ?? items.compactMap { $0.account }.first,
                planLabel: account?.planLabel ?? account?.plan,
                stale: (account?.stale ?? false) || sortedItems.allSatisfy { $0.isStale },
                warning: account?.warning,
                notice: account?.notice ?? pInfo?.accountStatus?.notice ?? pInfo?.notice,
                quotas: sortedItems,
                resetCredits: account?.resetCredits,
                activeSessions: sessionsByProvider[vendor]?.count ?? 0,
                recentTokens: pInfo?.recent?.tokens ?? 0,
                recentUSD: pInfo?.recent?.costs["USD"] ?? 0
            )
        }

        return groups.sorted { lhs, rhs in
            let rl = ProviderStyle.rank(lhs.vendor)
            let rr = ProviderStyle.rank(rhs.vendor)
            if rl != rr { return rl < rr }
            return lhs.displayName < rhs.displayName
        }
    }

    func group(for vendor: String) -> ProviderQuotaGroup? {
        groupedQuotas.first { $0.vendor == vendor }
    }

    func sessions(for vendor: String) -> [SessionItem] {
        (snapshot?.sessions ?? []).filter { $0.effectiveProvider == vendor }
    }

    var activeSessionCount: Int {
        (snapshot?.sessions ?? []).filter { $0.isRunning }.count
    }

    // MARK: - LaunchAgent Management

    func refreshLaunchAtLogin() {
        launchAtLogin = FileManager.default.fileExists(atPath: Self.launchAgentURL.path)
    }

    func updateLaunchAgent(enabled: Bool) {
        let url = Self.launchAgentURL
        if enabled {
            let appPath = "/Applications/SwiftHUD.app"
            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <!-- Agent HUD autostart -->
            <plist version="1.0">
            <dict>
                <key>Label</key>
                <string>\(Self.bundleId)</string>
                <key>ProgramArguments</key>
                <array>
                    <string>/usr/bin/open</string>
                    <string>-g</string>
                    <string>-a</string>
                    <string>\(appPath)</string>
                    <string>--args</string>
                    <string>--background</string>
                </array>
                <key>RunAtLoad</key>
                <true/>
                <key>LimitLoadToSessionType</key>
                <string>Aqua</string>
            </dict>
            </plist>
            """
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? plist.write(to: url, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
        refreshLaunchAtLogin()
        setSetting(key: "launchAtLogin", value: launchAtLogin)
    }

    func currentProcessMemoryMB() -> (appMB: Double, engineMB: Double) {
        func rssMB(for pid: Int32) -> Double {
            guard pid > 0 else { return 0 }
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/ps")
            task.arguments = ["-o", "rss=", "-p", "\(pid)"]
            let pipe = Pipe()
            task.standardOutput = pipe
            try? task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "0"
            return (Double(str) ?? 0) / 1024.0
        }
        return (rssMB(for: ProcessInfo.processInfo.processIdentifier), rssMB(for: enginePID))
    }
}
