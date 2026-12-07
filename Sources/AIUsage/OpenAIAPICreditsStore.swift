import AIUsageCore
import Combine
import Darwin
import Foundation

@MainActor
final class OpenAIAPICreditsStore: ObservableObject {
    private enum Keys {
        static let enabled = "openAIAPICreditsEnabled"
        static let allowance = "openAIAPICreditAllowance"
        static let checkpoints = "openAIAPICreditCheckpoints"
        static let grantSnapshot = "openAIAPICreditGrantSnapshot"
        static let manualPeriod = "openAIAPICreditManualPeriod"
    }

    private static let keyFileURL = HookInstaller.supportDir.appendingPathComponent("openai-api.key")

    static let adminKeysURL = URL(string: "https://platform.openai.com/settings/organization/admin-keys")!
    static let creditGrantsURL = URL(string: "https://platform.openai.com/settings/organization/billing/credit-grants")!

    enum Issue: Error, Equatable {
        case keyFile
        case invalidKey
        case unauthorized
        case http(Int)
        case malformed
        case network
    }

    struct GrantSnapshot: Codable, Equatable {
        let total: Decimal
        let used: Decimal
        let observedAt: Date

        var remaining: Decimal { total - used }
        var isValid: Bool { total > 0 && used >= 0 && used <= total }

        static func load(from defaults: UserDefaults) -> Self? {
            guard let raw = defaults.string(forKey: Keys.grantSnapshot) else { return nil }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let snapshot = try? decoder.decode(Self.self, from: Data(raw.utf8)), snapshot.isValid else { return nil }
            return snapshot
        }
    }

    @Published var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            UserDefaults.standard.set(enabled, forKey: Keys.enabled)
            apiKeyDraft = ""
            restart()
        }
    }
    @Published var manualAllowance: Decimal {
        didSet {
            guard manualAllowance != oldValue else { return }
            UserDefaults.standard.set(NSDecimalNumber(decimal: manualAllowance).stringValue, forKey: Keys.allowance)
            let previous = oldValue > 0 ? oldValue : estimatedAllowance ?? 0
            if previous != effectiveAllowance { clearCheckpoint() }
            if (previous > 0) != (effectiveAllowance > 0) { restart(keepingMonthReading: true) }
        }
    }
    @Published private var checkpoints: CheckpointBook {
        didSet {
            guard checkpoints != oldValue else { return }
            UserDefaults.standard.set(CheckpointBook.encode(checkpoints.manual), forKey: Keys.checkpoints)
        }
    }
    @Published var apiKeyDraft = ""
    @Published var grantTotalDraft: Decimal = 0
    @Published var grantUsedDraft: Decimal = 0
    @Published var manualStartDraft: Date
    @Published var manualEndDraft: Date
    @Published private(set) var manualPeriod: DateInterval?
    @Published private(set) var hasAPIKey: Bool
    @Published private(set) var isRefreshing = false
    @Published private(set) var issue: Issue?
    @Published private(set) var now = Date()
    @Published private(set) var grantSnapshot: GrantSnapshot?
    @Published private var reading: Reading?
    @Published private var monthReading: Reading?
    @Published private var subscription: CodexSubscription?
    @Published private var codexUsage: CodexUsage?

    private struct Reading: Sendable {
        let period: DateInterval
        let buckets: [OpenAIAPICredits.CostBucket]
        let through: Date
        let updatedAt: Date

        var spend: Decimal { buckets.reduce(0) { $0 + $1.spend } }
    }

    private var calendarMonth: DateInterval { OpenAIAPICredits.calendarMonth(containing: now) }

    var monthSpend: Decimal? {
        guard let monthReading, monthReading.period == calendarMonth else { return nil }
        return monthReading.spend
    }

    var updatedAt: Date? {
        let monthUpdate = monthReading?.period == calendarMonth ? monthReading?.updatedAt : nil
        let cycleUpdate = reading?.period == cycle ? reading?.updatedAt : nil
        return [monthUpdate, cycleUpdate].compactMap { $0 }.min()
    }

    var spend: Decimal? {
        guard let reading, reading.period == cycle else { return nil }
        return max(0, reading.spend)
    }

    var spendPeriod: DateInterval? {
        guard let reading, reading.period == cycle else { return nil }
        return DateInterval(start: reading.period.start, end: min(reading.through, reading.period.end))
    }

    var spendingPoints: [UsageHistory.Point] {
        guard let reading, reading.period == cycle else { return [] }
        return OpenAIAPICredits.spendingPoints(buckets: reading.buckets, cycle: reading.period,
                                              through: reading.through, allowance: effectiveAllowance)
    }

    private var currentPlan: String? {
        guard let codexUsage, abs(now.timeIntervalSince(codexUsage.observedAt)) <= CodexStore.staleAfter,
              let plan = codexUsage.planType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !plan.isEmpty, plan != "unknown" else { return nil }
        return plan
    }

    var billingCycle: OpenAIAPICredits.BillingCycle? {
        OpenAIAPICredits.billingCycle(containing: now, subscription: subscription,
                                     manualPeriod: manualPeriod, currentPlan: currentPlan)
    }

    var cycle: DateInterval? { billingCycle?.period }

    var estimatedAllowance: Decimal? { OpenAIAPICredits.standardAllowance(for: currentPlan ?? subscription?.plan) }

    var effectiveAllowance: Decimal { manualAllowance > 0 ? manualAllowance : estimatedAllowance ?? 0 }

    private var budgetCycle: DateInterval? { effectiveAllowance > 0 ? cycle : nil }

    var canSaveManualPeriod: Bool {
        manualStartDraft < manualEndDraft
            && (manualPeriod?.start != manualStartDraft || manualPeriod?.end != manualEndDraft)
    }

    var budgetWindow: UsageWindow? {
        guard let cycle = budgetCycle, let spend, let reading else { return nil }
        let usedPercent = NSDecimalNumber(decimal: spend / effectiveAllowance * 100).doubleValue
        guard usedPercent.isFinite else { return nil }
        return UsageWindow(kind: .month, usedPercent: usedPercent, resetsAt: cycle.end, observedAt: reading.updatedAt)
    }

    var pace: Pace? {
        guard let window = budgetWindow, let cycle else { return nil }
        return OpenAIAPICredits.pace(for: window, cycle: cycle, now: now, checkpoint: checkpoints.checkpoint(for: window))
    }

    var canRepace: Bool { CheckpointBook.canRepace(budgetWindow, now: now) }

    func repaceFromNow() {
        now = Date()
        guard let window = budgetWindow, canRepace else { return }
        checkpoints.repace(window, now: now)
    }

    func clearCheckpoint() {
        checkpoints.clear(.month)
    }

    private var refreshTask: Task<Void, Never>?
    private var timer: Timer?
    private var lastPollAt: Date?
    private var menuOpenedAt: Date?
    private var jitter = Double.random(in: RefreshPolicy.jitter)
    private var codexReadings: AnyCancellable?

    init(codex: CodexStore) {
        let defaults = UserDefaults.standard
        enabled = defaults.bool(forKey: Keys.enabled)
        manualAllowance = Decimal(string: defaults.string(forKey: Keys.allowance) ?? "",
                                  locale: Locale(identifier: "en_US_POSIX")) ?? 0
        checkpoints = CheckpointBook(manual: CheckpointBook.decode(defaults.data(forKey: Keys.checkpoints)))
        let snapshot = GrantSnapshot.load(from: defaults)
        grantSnapshot = snapshot
        grantTotalDraft = snapshot?.total ?? 0
        grantUsedDraft = snapshot?.used ?? 0
        let manual = defaults.data(forKey: Keys.manualPeriod).flatMap { try? JSONDecoder().decode(DateInterval.self, from: $0) }
        manualPeriod = manual
        let minute = Self.currentMinute()
        manualStartDraft = manual?.start ?? minute
        manualEndDraft = manual?.end ?? minute
        hasAPIKey = FileManager.default.fileExists(atPath: Self.keyFileURL.path)
        codexUsage = codex.usage
        codexReadings = codex.$usage.dropFirst().receive(on: RunLoop.main).sink { [weak self] usage in
            self?.updateCodexUsage(usage)
        }
        if enabled { refresh() }
    }

    private func updateCodexUsage(_ usage: CodexUsage?) {
        let previousCycle = budgetCycle
        let previousAllowance = effectiveAllowance
        now = Date()
        codexUsage = usage
        clearCheckpointIfEstimateChanged(from: previousAllowance)
        if previousCycle != budgetCycle { restart(keepingMonthReading: true) }
    }

    private func clearCheckpointIfEstimateChanged(from previous: Decimal) {
        // A cold launch can briefly have no plan reading. Keep the saved checkpoint until an
        // actual change in the budget is observed.
        if previous > 0, effectiveAllowance > 0, previous != effectiveAllowance { clearCheckpoint() }
    }

    func saveManualPeriod() {
        guard canSaveManualPeriod else { return }
        let period = DateInterval(start: manualStartDraft, end: manualEndDraft)
        guard let data = try? JSONEncoder().encode(period) else { return }
        UserDefaults.standard.set(data, forKey: Keys.manualPeriod)
        useManualPeriod(period)
    }

    func clearManualPeriod() {
        UserDefaults.standard.removeObject(forKey: Keys.manualPeriod)
        let minute = Self.currentMinute()
        manualStartDraft = minute
        manualEndDraft = minute
        useManualPeriod(nil)
    }

    private static func currentMinute() -> Date {
        let now = Date()
        return Calendar.current.dateInterval(of: .minute, for: now)?.start ?? now
    }

    private func useManualPeriod(_ period: DateInterval?) {
        now = Date()
        let previousCycle = cycle
        manualPeriod = period
        if cycle != previousCycle { clearCheckpoint() }
        restart(keepingMonthReading: true)
    }

    func recordGrantSnapshot() {
        let snapshot = GrantSnapshot(total: grantTotalDraft, used: grantUsedDraft, observedAt: Date())
        guard snapshot.isValid else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: Keys.grantSnapshot)
        grantSnapshot = snapshot
    }

    func clearGrantSnapshot() {
        UserDefaults.standard.removeObject(forKey: Keys.grantSnapshot)
        grantSnapshot = nil
        grantTotalDraft = 0
        grantUsedDraft = 0
    }

    func saveKey() {
        let key = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        guard key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            issue = .invalidKey
            return
        }
        do {
            try Self.writeKey(key)
        } catch {
            issue = .keyFile
            return
        }
        hasAPIKey = true
        apiKeyDraft = ""
        clearCheckpoint()
        clearGrantSnapshot()
        restart()
    }

    func removeKey() {
        do {
            try FileManager.default.removeItem(at: Self.keyFileURL)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            // The key was already removed.
        } catch {
            issue = .keyFile
            return
        }
        apiKeyDraft = ""
        hasAPIKey = false
        clearCheckpoint()
        clearGrantSnapshot()
        restart()
    }

    private static func writeKey(_ key: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: HookInstaller.supportDir, withIntermediateDirectories: true)
        let staging = HookInstaller.supportDir.appendingPathComponent(".openai-api-\(UUID().uuidString)")
        // Give the empty file owner-only permissions before writing the credential.
        guard fm.createFile(atPath: staging.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? fm.removeItem(at: staging) }
        let file = try FileHandle(forWritingTo: staging)
        defer { try? file.close() }
        try file.write(contentsOf: Data(key.utf8))
        // Rename within the same directory so a refresh sees either the old key or the whole new one.
        guard rename(staging.path, keyFileURL.path) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private func loadKey() -> String? {
        do {
            let key = try String(contentsOf: Self.keyFileURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            hasAPIKey = true
            guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
                issue = .invalidKey
                return nil
            }
            return key
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            hasAPIKey = false
            reading = nil
            monthReading = nil
            issue = nil
            return nil
        } catch {
            issue = .keyFile
            return nil
        }
    }

    private func restart(keepingMonthReading: Bool = false) {
        refreshTask?.cancel()
        refreshTask = nil
        timer?.invalidate()
        timer = nil
        lastPollAt = nil
        reading = nil
        if !keepingMonthReading { monthReading = nil }
        issue = nil
        isRefreshing = false
        if enabled { refresh() }
    }

    func tick() {
        now = Date()
        menuOpenedAt = now
        guard enabled else { return }
        if monthSpend == nil || (budgetCycle != nil && spend == nil)
            || (updatedAt.map { now.timeIntervalSince($0) > CodexStore.refreshOnOpenAfter } ?? true) {
            refresh()
        } else if !isRefreshing {
            scheduleNextPoll()
        }
    }

    private func scheduleNextPoll() {
        timer?.invalidate()
        timer = nil
        guard enabled, hasAPIKey else { return }
        let info = ProcessInfo.processInfo
        let constrained = info.isLowPowerModeEnabled || info.thermalState == .serious || info.thermalState == .critical
        let now = Date()
        let wait = RefreshPolicy.delay(now: now, lastMenuOpenAt: menuOpenedAt, constrained: constrained,
                                       idleCap: CodexStore.idleCap) * jitter
        let due = (lastPollAt ?? now).addingTimeInterval(wait).timeIntervalSince(now)
        var resets = [calendarMonth.end]
        if effectiveAllowance > 0 {
            if let cycle { resets.append(cycle.end) }
            if let manualPeriod { resets.append(manualPeriod.start) }
        }
        let fireIn = RefreshPolicy.wait(due, wakingForResets: resets, now: now)
        timer = Timer.scheduledTimer(withTimeInterval: max(fireIn, 1), repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        guard enabled, refreshTask == nil else { return }
        timer?.invalidate()
        timer = nil
        let requestTime = Date()
        let previousAllowance = effectiveAllowance
        now = requestTime

        let latestSubscription = CodexStore.readSubscription()
        if latestSubscription != subscription { subscription = latestSubscription }
        clearCheckpointIfEstimateChanged(from: previousAllowance)
        guard let key = loadKey() else { return }
        lastPollAt = requestTime
        jitter = Double.random(in: RefreshPolicy.jitter)
        let month = calendarMonth
        let currentCycle = budgetCycle
        if monthReading?.period != month { monthReading = nil }
        if let reading, reading.period != currentCycle {
            if reading.period.end == currentCycle?.end { clearCheckpoint() }
            self.reading = nil
        }

        isRefreshing = true
        issue = nil
        refreshTask = Task { [weak self] in
            async let monthResult = Self.fetchReading(apiKey: key, period: month, now: requestTime)
            let cycleResult: Result<Reading, Issue>?
            if let currentCycle, currentCycle != month {
                cycleResult = await Self.fetchReading(apiKey: key, period: currentCycle, now: requestTime)
            } else {
                cycleResult = currentCycle == month ? await monthResult : nil
            }
            let monthly = await monthResult
            guard !Task.isCancelled, let self else { return }
            switch monthly {
            case .success(let value): self.monthReading = value
            case .failure(let issue): self.issue = issue
            }
            if let cycleResult {
                switch cycleResult {
                case .success(let value): self.reading = value
                case .failure(let issue): if self.issue == nil { self.issue = issue }
                }
            }
            self.now = Date()
            self.refreshTask = nil
            self.isRefreshing = false
            let nextCycle = self.budgetCycle
            if self.calendarMonth != month || nextCycle != currentCycle {
                self.refresh()
            } else {
                self.scheduleNextPoll()
            }
        }
    }

    private nonisolated static func fetchReading(apiKey: String, period: DateInterval,
                                                 now: Date) async -> Result<Reading, Issue> {
        do {
            let buckets = try await OpenAIAPICreditsClient.fetchCosts(apiKey: apiKey, period: period, now: now)
            return .success(Reading(period: period, buckets: buckets.filter { $0.end > period.start },
                                    through: now, updatedAt: Date()))
        } catch {
            return .failure(issue(for: error))
        }
    }

    private nonisolated static func issue(for error: Error) -> Issue {
        switch error {
        case OpenAIAPICreditsClient.FetchError.http(401), OpenAIAPICreditsClient.FetchError.http(403):
            return .unauthorized
        case let OpenAIAPICreditsClient.FetchError.http(status): return .http(status)
        case OpenAIAPICreditsClient.FetchError.malformed, is DecodingError: return .malformed
        default: return .network
        }
    }
}
