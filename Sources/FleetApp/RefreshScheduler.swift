import Combine
import FleetAdapters
import FleetCore
import Foundation

/// 统一调度：每个 provider 独立轮询；失败指数退避，成功清零；
/// 手动刷新 3 秒防抖。失败时保留旧数值及其原始时间，并显示失败状态。
@MainActor
final class RefreshScheduler: ObservableObject {
    @Published private(set) var snapshots: [Provider: ProviderQuotaSnapshot] = [:]
    @Published private(set) var isRefreshing = false
    @Published private(set) var dailyCredits: [Provider: DailyCreditStatus] = [:]
    @Published private(set) var claimingCredits: Set<Provider> = []

    private let settings: AppSettings
    private let adapters: [any QuotaAdapter]
    private let cacheDirectoryURL: URL?
    private var pollTasks: [Provider: Task<Void, Never>] = [:]
    private var backoff: [Provider: TimeInterval] = [:]
    private var lastManualRefresh = Date.distantPast
    /// Poll loop and manual refresh can overlap; share one request per provider instead of sending two.
    private var inFlight: [Provider: Task<Void, Never>] = [:]
    private var dailyInFlight: [Provider: Task<DailyCreditStatus, Never>] = [:]

    init(
        settings: AppSettings,
        adapters: [any QuotaAdapter] = [CodexAdapter(), GeminiAdapter(), AntigravityAdapter(), GrokBotAdapter(), MuseAdapter(), WorkBuddyAdapter(), QwenWorkAdapter()],
        cacheDirectoryURL: URL? = nil
    ) {
        self.settings = settings
        self.adapters = adapters
        self.cacheDirectoryURL = cacheDirectoryURL
        restore()
    }

    func start() {
        for adapter in adapters {
            pollTasks[adapter.provider]?.cancel()
            pollTasks[adapter.provider] = Task {
                await self.pollLoop(for: adapter)
            }
        }
    }

    func stop() {
        pollTasks.values.forEach { $0.cancel() }
        pollTasks.removeAll()
    }

    /// 自动刷新总开关（菜单里的 Toggle 用）
    func setAutoRefresh(_ enabled: Bool) {
        if enabled {
            start()
        } else {
            stop()
        }
    }

    /// 手动刷新（3 秒防抖）
    func refreshAll() async {
        guard Date().timeIntervalSince(lastManualRefresh) > 3 else { return }
        lastManualRefresh = Date()
        isRefreshing = true
        defer { isRefreshing = false }
        for adapter in adapters {
            await refresh(adapter: adapter)
        }
    }

    /// Opening the panel also checks today's eligibility when automatic quota refresh is off.
    func refreshDailyCredits() async {
        for adapter in adapters {
            if let daily = adapter as? any DailyCreditAdapter { await refreshDailyCredit(adapter: daily) }
        }
    }

    /// Only a card button calls this method. Polling never awards credits.
    func claimDailyCredit(for provider: Provider) async -> DailyCreditStatus {
        guard let adapter = adapters.first(where: { $0.provider == provider }) as? any DailyCreditAdapter,
              !claimingCredits.contains(provider) else {
            return DailyCreditStatus(.error, note: "正在处理领取请求")
        }
        claimingCredits.insert(provider)
        defer { claimingCredits.remove(provider) }
        if let pending = inFlight[provider] { await pending.value }
        // Finish any older eligibility request before replacing it with the claim result.
        if let pending = dailyInFlight[provider] { _ = await pending.value }
        let result = await adapter.claimDailyCredit()
        dailyCredits[provider] = result
        persistDailyCredits()
        if result.state == .claimed { await refresh(adapter: adapter, allowDuringClaim: true) }
        return result
    }

    private func refreshDailyCredit(adapter: any DailyCreditAdapter) async {
        let provider = adapter.provider
        guard !claimingCredits.contains(provider) else { return }
        if let pending = dailyInFlight[provider] { _ = await pending.value; return }
        let task = Task { await adapter.dailyCreditStatus() }
        dailyInFlight[provider] = task
        let result = await task.value
        dailyInFlight[provider] = nil
        guard !claimingCredits.contains(provider) else { return }
        dailyCredits[provider] = result
        persistDailyCredits()
    }

    // MARK: - private

    private func pollLoop(for adapter: any QuotaAdapter) async {
        while !Task.isCancelled {
            await refresh(adapter: adapter)
            let wait = interval(for: adapter.provider) + (backoff[adapter.provider] ?? 0)
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }

    private func refresh(adapter: any QuotaAdapter, allowDuringClaim: Bool = false) async {
        guard allowDuringClaim || !claimingCredits.contains(adapter.provider) else { return }
        if let running = inFlight[adapter.provider] { return await running.value }
        let task = Task {
            await self.fetchAndStore(adapter: adapter)
            self.inFlight[adapter.provider] = nil
        }
        inFlight[adapter.provider] = task
        await task.value
    }

    private func fetchAndStore(adapter: any QuotaAdapter) async {
        let snap = await adapter.fetchSnapshot()
        persistRefreshAttempt(snap)
        snapshots[adapter.provider] = snap.preservingAvailableData(from: snapshots[adapter.provider])
        backoff[adapter.provider] = RefreshBackoff.next(
            current: backoff[adapter.provider] ?? 0, snapshot: snap
        )
        // 只缓存实际取得的额度；失败快照不能抹掉上次成功的数据。
        if !snap.windows.isEmpty { persist(snap) }
        if let daily = adapter as? any DailyCreditAdapter { await refreshDailyCredit(adapter: daily) }
    }

    private func interval(for provider: Provider) -> TimeInterval {
        switch provider {
        case .claude: return 300 // 用量接口每 5 分钟查询；429 冷却由适配器执行
        case .codex: return settings.codexRefreshInterval
        case .grokBot: return 300
        case .gemini, .antigravity, .muse, .workBuddy, .qwenWork, .qoder: return 300
        }
    }

    // MARK: - 缓存（额度、状态、来源和时间戳，不含任何凭证）

    private func cacheURL() -> URL? {
        let dir = cacheDirectoryURL ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("AgentFleetMonitor", isDirectory: true)
        guard let dir else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("last-snapshots.json")
    }

    private struct RefreshAttempt: Codable {
        let status: SnapshotStatus
        let checkedAt: Date
        let source: String
        let note: String?
    }

    /// Keep the last attempt separate from successful quota data. These adapters
    /// supply fixed diagnostic messages, never raw errors, URLs or credentials.
    private func persistRefreshAttempt(_ snap: ProviderQuotaSnapshot) {
        guard [.codex, .gemini, .antigravity].contains(snap.provider),
              let directory = cacheURL()?.deletingLastPathComponent() else { return }
        let url = directory.appendingPathComponent("last-refresh-status.json")
        var values: [String: RefreshAttempt] = [:]
        if let data = try? Data(contentsOf: url),
           let previous = try? JSONDecoder().decode([String: RefreshAttempt].self, from: data) { values = previous }
        values[snap.provider.rawValue] = RefreshAttempt(status: snap.status, checkedAt: Date(), source: snap.source, note: snap.note)
        if let data = try? JSONEncoder().encode(values) { try? data.write(to: url, options: .atomic) }
    }

    private func persist(_ snap: ProviderQuotaSnapshot) {
        guard let url = cacheURL() else { return }
        var all: [String: ProviderQuotaSnapshot] = [:]
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: ProviderQuotaSnapshot].self, from: data) {
            all = decoded
        }
        all[snap.provider.rawValue] = snap
        if let data = try? JSONEncoder().encode(all) {
            try? data.write(to: url)
        }
    }

    private func persistDailyCredits() {
        guard let directory = cacheURL()?.deletingLastPathComponent() else { return }
        let values = Dictionary(uniqueKeysWithValues: dailyCredits.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(values) {
            try? data.write(to: directory.appendingPathComponent("last-daily-credits.json"), options: .atomic)
        }
        // Diagnostic metadata only. Never restore it: a new day/account requires a fresh server check.
    }

    private func restore() {
        guard let url = cacheURL(),
              let data = try? Data(contentsOf: url),
              let all = try? JSONDecoder().decode([String: ProviderQuotaSnapshot].self, from: data)
        else { return }
        for (key, snap) in all {
            if let provider = Provider(rawValue: key), Provider.monitored.contains(provider), !snap.windows.isEmpty {
                snapshots[provider] = ProviderQuotaSnapshot(
                    provider: provider, windows: snap.windows, fetchedAt: snap.fetchedAt,
                    status: .stale, source: snap.source,
                    note: "上次保存的数据，等待刷新",
                    quotaGroups: snap.quotaGroups
                )
            }
        }
    }
}
