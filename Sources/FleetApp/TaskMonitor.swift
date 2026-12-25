import Combine
import FleetAdapters
import FleetCore
import Foundation

@MainActor
final class TaskMonitor: ObservableObject {
    static let shared = TaskMonitor()
    @Published private(set) var tasks: [AgentTaskRecord] = []
    @Published private(set) var issues: [String] = []
    @Published private(set) var checkedAt: Date?
    @Published private(set) var currentTasks: [AgentTaskRecord] = []
    /// Last cleared task, offered briefly for undo in the task area.
    @Published private(set) var lastDismissed: AgentTaskRecord?
    private var selection = TaskListSelection()
    private var undoExpiry: Task<Void, Never>?
    private let geminiReader = GeminiTaskReader()
    private var geminiTasks: [AgentTaskRecord] = []
    private var geminiAccountPrefix: String?
    private var geminiIssue: String?
    private let antigravityReader = AntigravityTaskReader()
    private var antigravityTasks: [AgentTaskRecord] = []
    private var antigravityAccountPrefix: String?
    private var antigravityIssue: String?
    private var localIssue: String?
    private let selectionURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/AgentFleetMonitor/task-list-selection.json")
    init() {
        if let data = try? Data(contentsOf: selectionURL),
           let saved = try? JSONDecoder().decode(TaskListSelection.self, from: data) { selection = saved }
        publishSelection()
    }
    func dismiss(_ task: AgentTaskRecord) {
        selection.dismiss(task)
        lastDismissed = task
        publishSelection()
        saveSelection()
        undoExpiry?.cancel()
        undoExpiry = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.lastDismissed = nil
        }
    }
    func undoDismiss() {
        guard let task = lastDismissed else { return }
        selection.restore(task)
        lastDismissed = nil
        undoExpiry?.cancel()
        undoExpiry = nil
        publishSelection()
        saveSelection()
    }
    private func publishSelection() {
        currentTasks = selection.records.values.filter { task in
            Provider.taskProviders.contains(task.provider) && (task.provider != .claude || task.source == "claude-cli-sessions")
                && (task.source != GeminiTaskReader.source || geminiAccountPrefix.map { task.id.hasPrefix($0) } == true)
                && (task.source != AntigravityTaskReader.source || antigravityAccountPrefix.map { task.id.hasPrefix($0) } == true)
        }.sorted { $0.updatedAt > $1.updatedAt }
    }
    private func saveSelection() {
        if let data = try? Self.encoder.encode(selection) { writeIfChanged(data, to: selectionURL) }
    }
    /// Refresh runs every 5 seconds; skip identical rewrites to avoid constant disk writes.
    private var lastWritten: [URL: Data] = [:]
    /// Sorted keys keep dictionary output stable so unchanged content compares equal.
    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return e }()
    private func writeIfChanged(_ data: Data, to url: URL) {
        guard lastWritten[url] != data else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? data.write(to: url, options: .atomic)) != nil { lastWritten[url] = data }
    }
    private var loop: Task<Void, Never>?
    private var geminiLoop: Task<Void, Never>?
    private var antigravityLoop: Task<Void, Never>?
    private var refreshing = false
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        // Remote Gemini queries have their own loop so network delays never hold up local sources.
        geminiLoop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshGemini()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        antigravityLoop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshAntigravity()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func refreshAntigravity() async {
        var received: [AgentTaskRecord]?
        do { received = try await antigravityReader.read() } catch { }
        let matches = await antigravityReader.matchesCurrentAccount()
        let scope = matches ? await antigravityReader.accountScope : nil
        antigravityAccountPrefix = scope.map { "antigravity:\($0):" }
        antigravityIssue = await antigravityReader.issue
        selection.restrict(source: AntigravityTaskReader.source, idPrefix: antigravityAccountPrefix)
        antigravityTasks = (received ?? antigravityTasks.map { $0.unconfirmed() }).filter { task in
            antigravityAccountPrefix.map { task.id.hasPrefix($0) } == true
        }
        publishTasks(tasks.filter { $0.source != AntigravityTaskReader.source } + antigravityTasks)
    }
    private func refreshGemini() async {
        var received: [AgentTaskRecord]?
        do { received = try await geminiReader.read() } catch { }
        let accountMatches = await geminiReader.matchesCurrentAccount()
        let scope = accountMatches ? await geminiReader.accountScope : nil
        geminiAccountPrefix = scope.map { "gemini:\($0):" }
        geminiIssue = await geminiReader.issue
        selection.restrict(source: GeminiTaskReader.source, idPrefix: geminiAccountPrefix)
        if let received {
            geminiTasks = received.filter { task in geminiAccountPrefix.map { task.id.hasPrefix($0) } == true }
        }
        else {
            geminiTasks = geminiTasks.filter { task in
                geminiAccountPrefix.map { task.id.hasPrefix($0) } == true
            }.map { $0.unconfirmed() }
        }
        publishTasks(tasks.filter { $0.source != GeminiTaskReader.source } + geminiTasks)
    }
    /// The hook rewrites a session's event file on every event, so its mtime is the last activity.
    /// Match the 14-day task list window; older events (and their lock files) are not shown.
    nonisolated static func pruneClaudeEvents(now: Date = Date()) {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AgentFleetMonitor/task-events/claude")
        let cutoff = now.addingTimeInterval(-14 * 86_400)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for file in files where file.pathExtension == "json" {
            guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  modified < cutoff else { continue }
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: file.deletingPathExtension().appendingPathExtension("lock"))
        }
    }
    func refresh() async {
        guard !refreshing else { return }; refreshing = true
        defer { refreshing = false }
        let result = await Task.detached(priority: .utility) { () -> ([AgentTaskRecord], [String]) in
            var values: [AgentTaskRecord] = []; var failed: [String] = []
            do { values += try LocalTaskReader.codex() } catch { failed.append("codex-local-turns") }
            do { values += try LocalTaskReader.cay() } catch { failed.append("codex-cay-local-turns") }
            do { values += try ClaudeCLITaskReader.read() } catch { failed.append("claude-cli-sessions") }
            do { values += try LocalTaskReader.workBuddy() } catch { failed.append("workbuddy-local-sessions") }
            return (values, failed)
        }.value
        let receivedIDs = Set(result.0.map(\.id))
        let retained = tasks.filter { result.1.contains($0.source) && !receivedIDs.contains($0.id) }.map { $0.unconfirmed() }
        let geminiMatches = await geminiReader.matchesCurrentAccount()
        let geminiScope = geminiMatches ? await geminiReader.accountScope : nil
        let prefix = geminiScope.map { "gemini:\($0):" }
        if prefix != geminiAccountPrefix {
            geminiAccountPrefix = prefix
            selection.restrict(source: GeminiTaskReader.source, idPrefix: prefix)
            geminiTasks = geminiTasks.filter { task in prefix.map { task.id.hasPrefix($0) } == true }
        }
        let antigravityMatches = await antigravityReader.matchesCurrentAccount()
        let antigravityScope = antigravityMatches ? await antigravityReader.accountScope : nil
        let antigravityPrefix = antigravityScope.map { "antigravity:\($0):" }
        if antigravityPrefix != antigravityAccountPrefix {
            antigravityAccountPrefix = antigravityPrefix
            selection.restrict(source: AntigravityTaskReader.source, idPrefix: antigravityPrefix)
            antigravityTasks = antigravityTasks.filter { task in antigravityPrefix.map { task.id.hasPrefix($0) } == true }
        }
        let names = ["codex-local-turns": "Codex", "codex-cay-local-turns": "cay", "claude-cli-sessions": "cld", "workbuddy-local-sessions": "WorkBuddy"]
        let failedNames = result.1.compactMap { names[$0] }.joined(separator: "、")
        localIssue = failedNames.isEmpty ? nil : "\(failedNames) 暂不可读，保留上次状态"
        checkedAt = Date()
        publishTasks(result.0 + retained + geminiTasks + antigravityTasks)
    }
    private func publishTasks(_ values: [AgentTaskRecord]) {
        tasks = values.sorted {
            if $0.state.isActive != $1.state.isActive { return $0.state.isActive }
            return $0.updatedAt > $1.updatedAt
        }
        selection.update(tasks)
        publishSelection()
        saveSelection()
        let message = [localIssue, geminiIssue, antigravityIssue].compactMap { $0 }.joined(separator: "；")
        issues = message.isEmpty ? [] : [message]
        // Cache contains bounded display excerpts, never complete transcripts or tool input.
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AgentFleetMonitor")
        if let data = try? Self.encoder.encode(tasks) { writeIfChanged(data, to: dir.appendingPathComponent("last-task-status.json")) }
    }
}
