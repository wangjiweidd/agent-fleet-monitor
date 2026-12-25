import CryptoKit
import FleetCore
import Foundation
import Security

/// Only the existing local service's conversation summaries are requested; no transcript or mutations.
public actor AntigravityTaskReader {
    public static let source = "antigravity-desktop-tasks"
    public private(set) var accountScope: String?
    public private(set) var issue: String?
    public private(set) var checkedAt: Date?
    private let reader: () throws -> AntigravityConnection
    private let scopeReader: () -> Data?
    private let injectedSession: URLSession?
    private var fingerprint: Data?
    private var cached: [AgentTaskRecord] = []
    private var nextQuery = Date.distantPast
    private var pending: Task<[AgentTaskRecord], Error>?

    public init(session: URLSession? = nil, connectionReader: (() throws -> AntigravityConnection)? = nil,
                scopeReader: (() -> Data?)? = nil) {
        injectedSession = session
        reader = connectionReader ?? AntigravityLocalService.discover
        self.scopeReader = scopeReader ?? {
            let url = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/antigravity/credential-user-scope")
            guard let data = try? Data(contentsOf: url), !data.isEmpty, data.count <= 65_536 else { return nil }
            return data
        }
    }

    public func matchesCurrentAccount() -> Bool {
        guard let fingerprint, let data = scopeReader(), !data.isEmpty, data.count <= 65_536 else { return false }
        return Data(SHA256.hash(data: data)) == fingerprint
    }

    public func read(now: Date = Date()) async throws -> [AgentTaskRecord] {
        if let pending { return try await pending.value }
        let task = Task { try await self.refresh(now: now) }
        pending = task
        do { let result = try await task.value; pending = nil; return result }
        catch { pending = nil; throw error }
    }

    private func refresh(now: Date) async throws -> [AgentTaskRecord] {
        do {
            guard let data = scopeReader(), !data.isEmpty, data.count <= 65_536 else {
                fingerprint = nil; accountScope = nil; cached = []; throw AntigravityReadError.identity
            }
            let current = Data(SHA256.hash(data: data))
            if current != fingerprint {
                fingerprint = current; accountScope = current.prefix(16).map { String(format: "%02x", $0) }.joined()
                cached = []; issue = nil; nextQuery = .distantPast
            }
            guard now >= nextQuery else {
                if issue != nil { throw TaskReadError.unavailable }
                return cached
            }
            nextQuery = now.addingTimeInterval(30)
            let readConnection = reader
            let connection = try await Task.detached { try readConnection() }.value
            let response = try await query(connection)
            guard matchesCurrentAccount(), connection.isCurrent(), let scope = accountScope else {
                fingerprint = nil; accountScope = nil; cached = []; throw AntigravityReadError.identity
            }
            cached = try Self.parseResponse(response, accountScope: scope, now: now)
            checkedAt = now; issue = nil
            return cached
        } catch {
            if case AntigravityReadError.identity = error {
                fingerprint = nil; accountScope = nil; cached = []
            }
            if case TaskReadError.unavailable = error, issue != nil { }
            else { issue = Self.message(error) }
            throw error
        }
    }

    private func query(_ connection: AntigravityConnection) async throws -> Data {
        guard connection.isCurrent(), !connection.ports.isEmpty,
              connection.ports.allSatisfy({ (1...65535).contains($0) }) else { throw AntigravityReadError.identity }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.httpCookieStorage = nil; config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 5; config.timeoutIntervalForResource = 20
        config.connectionProxyDictionary = ["HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0]
        let session = injectedSession ?? URLSession(configuration: config, delegate: AntigravityTaskTrust(connection), delegateQueue: nil)
        defer { if injectedSession == nil { session.invalidateAndCancel() } }
        for port in connection.ports {
            guard connection.isCurrent() else { throw AntigravityReadError.identity }
            let url = URL(string: "https://127.0.0.1:\(port)/exa.language_server_pb.LanguageServerService/GetAllCascadeTrajectories")!
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
            request.httpMethod = "POST"; request.httpBody = Data("{}".utf8); request.httpShouldHandleCookies = false
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("1", forHTTPHeaderField: "connect-protocol-version")
            request.setValue(connection.csrfToken, forHTTPHeaderField: "x-codeium-csrf-token")
            let result: (data: Data, response: URLResponse, url: URL)
            do { result = try await AntigravityLocalService.data(for: request, session: session, connection: connection) }
            catch let error as AntigravityReadError { throw error }
            catch { continue }
            guard connection.isCurrent(), let http = result.response as? HTTPURLResponse, http.url == result.url else { throw AntigravityReadError.identity }
            if http.statusCode == 404 { continue }
            if http.statusCode == 429 {
                nextQuery = Date().addingTimeInterval(GeminiAdapter.retryDelay(http.value(forHTTPHeaderField: "Retry-After")))
            }
            guard http.statusCode == 200 else { throw AntigravityTaskHTTP.rejected(http.statusCode) }
            guard result.data.count <= 4_000_000 else { throw TaskReadError.schema }
            return result.data
        }
        throw TaskReadError.query
    }

    public static func parseResponse(_ data: Data, accountScope: String, now: Date = Date()) throws -> [AgentTaskRecord] {
        guard !accountScope.isEmpty, accountScope.count <= 128, data.count <= 4_000_000,
              let root = JSONHelpers.dictionary(from: data) else { throw TaskReadError.schema }
        guard let raw = root["trajectorySummaries"] ?? root["trajectory_summaries"] else {
            if root.isEmpty { return [] }; throw TaskReadError.schema
        }
        guard let summaries = raw as? [String: [String: Any]], summaries.count <= 1000 else { throw TaskReadError.schema }
        var records: [AgentTaskRecord] = []
        for (id, summary) in summaries {
            guard (1...128).contains(id.utf8.count), id.utf8.allSatisfy({
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
            }) else { throw TaskReadError.schema }
            guard let type = summary["trajectoryType"] as? String,
                  ["CORTEX_TRAJECTORY_TYPE_CASCADE", "CORTEX_TRAJECTORY_TYPE_INTERACTIVE_CASCADE"].contains(type) else { continue }
            let metadata = summary["trajectoryMetadata"] as? [String: Any] ?? [:]
            guard metadata["rootConversationId"] as? String == id else { continue }
            let annotations = summary["annotations"] as? [String: Any] ?? [:]
            if summary["isHidden"] as? Bool == true || annotations["isHidden"] as? Bool == true { continue }
            guard let text = summary["lastModifiedTime"] as? String, let date = timestamp(text),
                  date.timeIntervalSince1970 > 0, date <= now.addingTimeInterval(60) else { throw TaskReadError.schema }
            guard date >= now.addingTimeInterval(-14 * 86_400) else { continue }
            let rawTitle = annotations["title"] as? String ?? summary["summary"] as? String ?? "未命名会话"
            let title = cleanTitle(rawTitle)
            if title.lowercased().hasPrefix("automation:") { continue }
            let status = summary["status"] as? String ?? ""
            let reason = summary["latestExecutorTerminationReason"] as? String ?? ""
            let state: AgentTaskState
            switch status {
            case "CASCADE_RUN_STATUS_RUNNING", "CASCADE_RUN_STATUS_BUSY": state = .running
            case "CASCADE_RUN_STATUS_IDLE":
                state = reason == "EXECUTOR_TERMINATION_REASON_ERROR" ? .failed
                    : reason == "EXECUTOR_TERMINATION_REASON_USER_CANCELED" ? .interrupted : .idle
            default: state = .unknown
            }
            records.append(.init(id: "antigravity:\(accountScope):\(id)", provider: .antigravity,
                title: title.isEmpty ? "未命名会话" : title, projectPath: "", state: state,
                updatedAt: date, source: source, desktopSessionID: id))
        }
        return Array(records.sorted { $0.updatedAt > $1.updatedAt }.prefix(150))
    }

    private static func timestamp(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
    private static func cleanTitle(_ value: String) -> String {
        let redacted = value.replacingOccurrences(of: #"(?i)(?:sk-|sess-|ya29\.)[A-Za-z0-9_.-]+"#, with: "[已隐藏]", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b(?:Bearer\s+\S+|(?:access_token|refresh_token|api_key|client_secret)\s*[:=]\s*\S+)"#, with: "[已隐藏]", options: .regularExpression)
        return String(redacted.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
    }
    private static func message(_ error: Error) -> String {
        if let error = error as? AntigravityReadError {
            switch error {
            case .appClosed: return "请保持 Antigravity App 运行以读取任务"
            case .permission: return "Antigravity 任务读取需本机访问权限"
            case .identity: return "Antigravity 账号或服务已变化，正在重新核对"
            case .format: return "Antigravity 本机服务格式变化，等待适配"
            }
        }
        if case AntigravityTaskHTTP.rejected(let code) = error {
            if code == 429 { return "Antigravity 任务查询限流，冷却后重试" }
            if code == 401 { return "Antigravity 本机任务请求未通过验证" }
            return "Antigravity 任务请求未通过（HTTP \(code)），稍后重试"
        }
        if case TaskReadError.schema = error { return "Antigravity 任务响应格式变化，等待适配" }
        return "Antigravity 任务暂不可读，保留上次记录"
    }
}

private enum AntigravityTaskHTTP: Error { case rejected(Int) }
private final class AntigravityTaskTrust: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    let connection: AntigravityConnection
    init(_ connection: AntigravityConnection) { self.connection = connection }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, space.host == "127.0.0.1",
              connection.ports.contains(space.port), connection.isCurrent(), let trust = space.serverTrust else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
