import CryptoKit
import FleetCore
import Foundation

/// Reads existing desktop Agent conversations and their latest turn, never generates or resumes work.
public actor GeminiTaskReader {
    public static let source = "gemini-desktop-tasks"
    public private(set) var accountScope: String?
    public private(set) var issue: String?
    public private(set) var checkedAt: Date?
    private let directory: URL
    private let session: URLSession
    private let queryEnabled: Bool?
    private let keyReader: () async throws -> Data
    private let clientSecretReader: (String) throws -> String
    private let state = GeminiQueryState()
    private var sourceFingerprint: Data?
    private var cached: [AgentTaskRecord] = []
    private struct TurnObservation {
        let metadataDate: Date
        let record: AgentTaskRecord
    }
    private var turnCache: [String: TurnObservation] = [:]
    private var nextQuery = Date.distantPast
    private var pending: Task<[AgentTaskRecord], Error>?

    public init(directoryURL: URL? = nil, session: URLSession? = nil,
                queryEnabled: Bool? = nil, keyReader: (() async throws -> Data)? = nil,
                clientSecretReader: ((String) throws -> String)? = nil) {
        directory = directoryURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.google.GeminiMacOS")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        self.session = session ?? URLSession(configuration: configuration)
        self.queryEnabled = queryEnabled
        self.keyReader = keyReader ?? { try await GeminiKeychainBridge.read() }
        self.clientSecretReader = clientSecretReader ?? { try GeminiOAuthClient.secret(for: $0) }
    }

    public func read(now: Date = Date()) async throws -> [AgentTaskRecord] {
        if let pending { return try await pending.value }
        let task = Task { try await self.refresh(now: now) }
        pending = task
        do { let records = try await task.value; pending = nil; return records }
        catch { pending = nil; throw error }
    }

    /// UI ticks can hide an old account while an earlier network request is still pending.
    public func matchesCurrentAccount() -> Bool {
        guard let sourceFingerprint,
              let config = try? Data(contentsOf: directory.appendingPathComponent("account_config")),
              let alias = try? GeminiDesktopSession.currentAlias(config),
              let auth = try? Data(contentsOf: directory.appendingPathComponent("Data/\(alias)/auth")),
              auth.count <= 1_048_576 else { return false }
        return Data(SHA256.hash(data: config + auth)) == sourceFingerprint
    }

    private func refresh(now: Date) async throws -> [AgentTaskRecord] {
        guard queryEnabled ?? UserDefaults.standard.bool(forKey: GeminiAdapter.connectionKey) else {
            clearAccount(); issue = "请在设置中连接 Gemini 桌面 App"
            throw TaskReadError.unavailable
        }
        do {
            // Detect account/credential changes every local tick without opening the keychain or network.
            guard let config = try? Data(contentsOf: directory.appendingPathComponent("account_config")) else {
                clearAccount(); throw GeminiDesktopError.notSignedIn
            }
            guard let alias = try? GeminiDesktopSession.currentAlias(config) else {
                clearAccount(); throw GeminiDesktopError.format
            }
            guard let auth = try? Data(contentsOf: directory.appendingPathComponent("Data/\(alias)/auth")) else {
                clearAccount(); throw GeminiDesktopError.notSignedIn
            }
            guard auth.count <= 1_048_576 else { throw GeminiDesktopError.format }
            let fingerprint = Data(SHA256.hash(data: config + auth))
            if fingerprint != sourceFingerprint {
                clearAccount(); sourceFingerprint = fingerprint
            }
            guard now >= nextQuery else {
                if issue != nil { throw TaskReadError.unavailable }
                return cached.map { Self.expireActivity($0, now: now) }
            }
            nextQuery = now.addingTimeInterval(30)
            let keys = try await keyReader()
            let credential = try GeminiDesktopSession.read(directory: directory, keys: keys,
                                                           clientSecretReader: clientSecretReader)
            accountScope = Self.scope(for: credential.accountID)
            let token = try await state.accessToken(for: credential, session: session)
            let metadata = GeminiWire.encodeInteger(4, 21) + GeminiWire.encodeBytes(7, Data("zh-CN".utf8))
            let filter = GeminiWire.encodeInteger(4, 1) + GeminiWire.encodeInteger(5, 1)
            let request = GeminiWire.encodeInteger(1, 150) + GeminiWire.encodeBytes(3, filter)
                + GeminiWire.encodeBytes(4, metadata)
            let data = try await query("ListConversations", body: request, token: token)
            var records = try Self.parseList(data, accountScope: accountScope!, now: now)
            var detailCount = 0
            var automatedIDs = Set<String>()
            for index in records.indices where records[index].updatedAt >= now.addingTimeInterval(-14 * 86_400) {
                let record = records[index]
                if let previous = turnCache[record.id], previous.metadataDate == record.updatedAt,
                   !previous.record.state.isActive, previous.record.state != .unknown {
                    records[index].state = previous.record.state
                    records[index].updatedAt = max(record.updatedAt, previous.record.updatedAt)
                    continue
                }
                guard detailCount < 12 else { continue }
                detailCount += 1
                guard let id = record.desktopSessionID else { continue }
                let body = GeminiWire.encodeBytes(1, Data(id.utf8)) + GeminiWire.encodeInteger(2, 1)
                    + GeminiWire.encodeBytes(6, metadata) + GeminiWire.encodeInteger(11, 1)
                let turn = try await query("ListConversationTurns", body: body, token: token)
                if try Self.hasAutomatedTurn(GeminiWire.fields(turn)) {
                    automatedIDs.insert(record.id); continue
                }
                let observed = try Self.latestState(turn, now: now)
                if records[index].state == .unknown { records[index].state = observed.state }
                if let date = observed.date { records[index].updatedAt = max(record.updatedAt, date) }
                records[index] = Self.expireActivity(records[index], now: now)
                turnCache[record.id] = TurnObservation(metadataDate: record.updatedAt, record: records[index])
            }
            records.removeAll { automatedIDs.contains($0.id) }
            let ids = Set(records.map(\.id))
            turnCache = turnCache.filter { ids.contains($0.key) }
            cached = records; checkedAt = now; issue = nil
            return records
        } catch {
            if case GeminiTokenError.limited(let delay) = error { nextQuery = now.addingTimeInterval(delay) }
            if case TaskReadError.unavailable = error, issue != nil { }
            else { issue = Self.message(for: error) }
            throw error
        }
    }

    private func clearAccount() {
        accountScope = nil; sourceFingerprint = nil; cached = []; turnCache = [:]
        nextQuery = .distantPast; issue = nil
    }

    private func query(_ method: String, body: Data, token: String) async throws -> Data {
        // Fixed read-only allowlist; no model generation, task mutation or recovery endpoints.
        guard method == "ListConversations" || method == "ListConversationTurns" else { throw TaskReadError.query }
        let url = URL(string: "https://robinfrontend-pa.googleapis.com/$rpc/assistant.mobile.robin.RobinService/" + method)!
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"; request.httpBody = body
        request.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw TaskReadError.query }
        if http.statusCode == 429 {
            let delay = GeminiAdapter.retryDelay(http.value(forHTTPHeaderField: "Retry-After"))
            nextQuery = Date().addingTimeInterval(delay)
            throw GeminiTokenError.limited(delay)
        }
        if http.statusCode == 401 { await state.invalidateToken() }
        guard http.statusCode == 200 else { throw GeminiTokenError.rejected(http.statusCode) }
        guard data.count <= 1_048_576 else { throw GeminiDesktopError.format }
        return data
    }

    static func scope(for account: String) -> String {
        Data(SHA256.hash(data: Data(account.utf8))).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Native Conversation fields, not titles/recency, identify desktop Agent chats and task state.
    public static func parseList(_ data: Data, accountScope: String, now: Date = Date()) throws -> [AgentTaskRecord] {
        let fields = try GeminiWire.fields(data)
        var records: [AgentTaskRecord] = [], ids = Set<String>()
        for field in fields where field.number == 1 && field.wire == 2 {
            let conversation = try GeminiWire.fields(field.bytes)
            guard GeminiWire.integer(conversation, 15) == 1, GeminiWire.integer(conversation, 4) != 1 else { continue }
            guard let id = GeminiWire.string(conversation, 1), (1...128).contains(id.utf8.count),
                  id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                      (97...122).contains($0) || $0 == 45 || $0 == 95 }), ids.insert(id).inserted,
                  let timestamp = GeminiWire.bytes(conversation, 6), let date = try timestampDate(timestamp),
                  date <= now.addingTimeInterval(60) else { throw GeminiDesktopError.format }
            let rawTitle = GeminiWire.string(conversation, 2) ?? "未命名会话"
            let title = cleanTitle(rawTitle)
            guard !title.lowercased().hasPrefix("automation:") else { continue }
            let rawState = GeminiWire.integer(conversation, 19) ?? 0
            let taskState: AgentTaskState = [1: .idle, 2: .running, 3: .waitingInput, 4: .completed,
                                           5: .failed, 6: .interrupted][rawState] ?? .unknown
            let record = AgentTaskRecord(id: "gemini:\(accountScope):\(id)", provider: .gemini,
                title: title.isEmpty ? "未命名会话" : title, projectPath: "", state: taskState,
                updatedAt: date, source: source, desktopSessionID: id)
            records.append(expireActivity(record, now: now))
        }
        return records.sorted { $0.updatedAt > $1.updatedAt }.prefix(150).map { $0 }
    }

    public static func latestState(_ data: Data, now: Date = Date()) throws -> (state: AgentTaskState, date: Date?) {
        let root = try GeminiWire.fields(data)
        if try hasAutomatedTurn(root) { return (.unknown, nil) }
        let turns = try root.filter { $0.number == 1 && $0.wire == 2 }.map { field -> (AgentTaskState, Date?) in
            let turn = try GeminiWire.fields(field.bytes)
            // Scheduled/automated turns cannot become manually initiated desktop tasks.
            if turn.contains(where: { $0.number == 14 || $0.number == 15 }) { return (.unknown, nil) }
            let date = try GeminiWire.bytes(turn, 5).flatMap { try timestampDate($0) }
            guard let response = GeminiWire.bytes(turn, 4) else { return (.unknown, date) }
            let saved = try GeminiWire.fields(response)
            if GeminiWire.integer(saved, 16) == 1 { return (.failed, date) }
            if GeminiWire.integer(saved, 11) == 1 { return (.interrupted, date) }
            if GeminiWire.integer(saved, 21) == 1 { return (.waitingApproval, date) }
            if GeminiWire.integer(saved, 10) == 1 { return (.completed, date) }
            if GeminiWire.integer(saved, 10) == 0, let date,
               date <= now.addingTimeInterval(60), now.timeIntervalSince(date) <= 120 { return (.running, date) }
            return (.unknown, date)
        }
        let latest = turns.max(by: { ($0.1 ?? .distantPast) < ($1.1 ?? .distantPast) })
        guard latest?.1.map({ $0 <= now.addingTimeInterval(60) }) != false else { throw GeminiDesktopError.format }
        if let latest, latest.0 != .unknown { return (latest.0, latest.1) }
        if let payload = GeminiWire.bytes(root, 4) {
            let state = try GeminiWire.fields(payload)
            if GeminiWire.bytes(state, 1) != nil { return (.completed, latest?.1) }
            if let inProgress = GeminiWire.bytes(state, 2) {
                let kind = GeminiWire.integer(try GeminiWire.fields(inProgress), 1) ?? 0
                if [1, 2, 3, 5, 6, 7, 8].contains(kind),
                   latest?.1.map({ now.timeIntervalSince($0) <= 120 }) != false { return (.running, latest?.1) }
            }
        }
        return (.unknown, latest?.1)
    }

    private static func hasAutomatedTurn(_ root: [GeminiWire.Field]) throws -> Bool {
        for field in root where field.number == 1 && field.wire == 2 {
            if try GeminiWire.fields(field.bytes).contains(where: { $0.number == 14 || $0.number == 15 }) { return true }
        }
        return false
    }

    private static func expireActivity(_ record: AgentTaskRecord, now: Date) -> AgentTaskRecord {
        var copy = record
        if copy.state == .running && now.timeIntervalSince(copy.updatedAt) > 120 { copy.state = .unknown }
        return copy
    }

    private static func timestampDate(_ data: Data) throws -> Date? {
        let fields = try GeminiWire.fields(data)
        guard let seconds = GeminiWire.integer(fields, 1), seconds > 0, seconds <= 253_402_300_799,
              (GeminiWire.integer(fields, 2) ?? 0) <= 999_999_999 else { throw GeminiDesktopError.format }
        return Date(timeIntervalSince1970: Double(seconds) + Double(GeminiWire.integer(fields, 2) ?? 0) / 1e9)
    }

    private static func cleanTitle(_ value: String) -> String {
        let redacted = value.replacingOccurrences(of: #"(?i)(?:sk-|sess-|ya29\.)[A-Za-z0-9_.-]+"#,
            with: "[已隐藏]", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b(?:Bearer\s+\S+|(?:access_token|refresh_token|api_key|client_secret)\s*[:=]\s*\S+)"#,
                with: "[已隐藏]", options: .regularExpression)
        return String(redacted.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
    }

    private static func message(for error: Error) -> String {
        if let error = error as? GeminiDesktopError {
            switch error {
            case .keychain: return "请在设置中连接 Gemini，授权钥匙串访问"
            case .notSignedIn: return "请先在 Gemini 桌面 App 登录"
            case .helperMissing: return "Gemini 读取助手缺失，请更新 Agent Fleet"
            case .format: return "Gemini 任务响应格式变化，等待适配"
            }
        }
        if let error = error as? GeminiTokenError {
            switch error {
            case .invalidLogin: return "Gemini 桌面登录已失效，请在原 App 登录"
            case .limited: return "Gemini 任务查询限流，冷却后自动重试"
            case .rejected(let code): return "Gemini 任务请求未通过（HTTP \(code)），稍后自动重试"
            case .format: return "Gemini 查询令牌格式变化，等待适配"
            }
        }
        return "Gemini 任务暂不可读，保留上次记录"
    }
}
