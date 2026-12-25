import Foundation
import FleetCore

public enum ClaudeDesktopUsage {
    public static var isConfigured: Bool { ClaudeDesktopSession.isConfigured || ClaudeDesktopOAuthSession.isConfigured }
    public static func authorizeAccess() async -> Bool {
        await Task.detached { ClaudeDesktopSession.password(prompt: true) != nil }.value
    }
    /// 403 can be a request rejection rather than a signed-out user. Only 401 requests login.
    public static func responseStatus(_ httpStatus: Int, data: Data) -> SnapshotStatus {
        if httpStatus == 401 { return .authRequired }
        if httpStatus == 429 { return .stale }
        if httpStatus == 200, ClaudeSubscriptionUsage.parse(data) != nil { return .ok }
        return .error
    }
    private static let reader = Reader()
    static func read() async -> ClaudeSubscriptionUsage.ReadResult { await reader.read() }

    private actor Reader {
        private var inFlight: Task<Result, Never>?
        private var retryAt: Date?
        func read() async -> ClaudeSubscriptionUsage.ReadResult {
            if let inFlight { return await inFlight.value.result }
            if let retryAt, retryAt > Date() {
                return .init(values: nil, reason: "Claude 用量接口暂时限流，稍后自动重试", status: .stale)
            }
            let task = Task { await Self.request() }
            inFlight = task
            let result = await task.value
            inFlight = nil
            if result.limited { retryAt = Date().addingTimeInterval(result.retryDelay) }
            return result.result
        }
        private static func request() async -> Result {
            func failed(_ status: SnapshotStatus, _ note: String, limited: Bool = false, delay: TimeInterval = 900) -> Result {
                Result(result: .init(values: nil, reason: note, status: status), limited: limited, retryDelay: delay)
            }
            var request: URLRequest
            do {
                request = try await Task.detached { try Self.authenticatedRequest() }.value
            } catch ClaudeDesktopSession.Failure.keychain {
                return failed(.authRequired, "请在监控设置中点击「连接 Claude App」，允许钥匙串访问")
            } catch ClaudeDesktopSession.Failure.signedOut {
                return failed(.authRequired, "Claude App 暂无可读的有效会话，请检查 App 登录状态")
            } catch {
                return failed(.error, "Claude App 会话存储暂不可读，稍后自动重试")
            }
            request.timeoutInterval = 20
            let config = URLSessionConfiguration.ephemeral
            config.httpShouldSetCookies = false
            config.httpCookieStorage = nil
            config.timeoutIntervalForResource = 30
            let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { return failed(.error, "Claude App 用量响应不可读") }
                if http.statusCode == 429 {
                    return failed(.stale, "Claude 用量接口限流，稍后自动重试", limited: true,
                                  delay: ClaudeSubscriptionUsage.retryDelay(retryAfter: http.value(forHTTPHeaderField: "Retry-After")))
                }
                let status = responseStatus(http.statusCode, data: data)
                if status != .ok {
                    return failed(status, status == .authRequired ? "Claude App 登录已失效，请在 App 中重新登录" : "Claude App 用量请求失败（HTTP \(http.statusCode)）")
                }
                guard let values = ClaudeSubscriptionUsage.parse(data) else {
                    return failed(.error, "Claude App 用量响应不可读")
                }
                return Result(result: .init(values: values, reason: nil), limited: false, retryDelay: 0)
            } catch { return failed(.error, "Claude App 用量连接失败，稍后自动重试") }
        }
        private static func authenticatedRequest() throws -> URLRequest {
            // New native App auth takes precedence. The legacy Cookie path remains supported.
            if ClaudeDesktopOAuthSession.isConfigured {
                do {
                    let auth = try ClaudeDesktopOAuthSession.read()
                    var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
                    request.setValue("Bearer " + auth.token, forHTTPHeaderField: "Authorization")
                    request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
                    request.setValue("application/json", forHTTPHeaderField: "Accept")
                    return request
                } catch ClaudeDesktopSession.Failure.signedOut {
                    // Older App versions have config.json without a native token cache.
                }
            }
            let auth = try ClaudeDesktopSession.read()
            let url = URL(string: "https://claude.ai/api/organizations/\(auth.organization.uuidString.lowercased())/usage")!
            var request = URLRequest(url: url)
            request.setValue(auth.cookie, forHTTPHeaderField: "Cookie")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("https://claude.ai", forHTTPHeaderField: "Origin")
            request.setValue("https://claude.ai/settings/usage", forHTTPHeaderField: "Referer")
            return request
        }
        private struct Result {
            let result: ClaudeSubscriptionUsage.ReadResult
            let limited: Bool
            let retryDelay: TimeInterval
        }
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
