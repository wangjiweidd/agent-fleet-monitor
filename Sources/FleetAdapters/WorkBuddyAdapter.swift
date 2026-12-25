import Foundation
import CoreFoundation
import FleetCore

/// Website billing by default. Each transaction uses one explicitly selected session, with no source fallback.
public actor WorkBuddyAdapter: DailyCreditAdapter {
    public enum Source: Sendable { case chrome, desktop }
    public nonisolated let provider: Provider = .workBuddy
    private nonisolated let source: Source
    public nonisolated var sourceDescription: String {
        source == .chrome ? "workbuddy-web-credits" : "workbuddy-desktop-credits"
    }
    private let session: URLSession
    private let cookieReader: (@Sendable () throws -> String)?
    private enum Connection: Sendable { case desktop(WorkBuddyDesktopBridge), website(String) }
    private var cooldownUntil = Date.distantPast
    private var inFlight: Task<ProviderQuotaSnapshot, Never>?
    private var claimInFlight: Task<DailyCreditStatus, Never>?

    public init(source: Source = .chrome, session: URLSession? = nil, cookieReader: (@Sendable () throws -> String)? = nil) {
        self.source = source
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        self.session = session ?? URLSession(configuration: configuration, delegate: WorkBuddyNoRedirect(), delegateQueue: nil)
        self.cookieReader = cookieReader // Test injection; production reads only the selected source.
    }
    public static func authorizeAccess(source: Source = .chrome) async -> Bool {
        await Task.detached {
            source == .chrome ? WorkBuddyChromeSession.authorize() : (try? WorkBuddyDesktopBridge()) != nil
        }.value
    }
    public func fetchSnapshot() async -> ProviderQuotaSnapshot {
        if let inFlight { return await inFlight.value }
        if Date() < cooldownUntil { return failure(.stale, "请求限流，稍后自动重试") }
        let task = Task { await self.query() }; inFlight = task
        let snapshot = await task.value; inFlight = nil; return snapshot
    }
    private func failure(_ status: SnapshotStatus, _ note: String) -> ProviderQuotaSnapshot {
        ProviderQuotaSnapshot(provider: .workBuddy, windows: [], fetchedAt: Date(), status: status, source: sourceDescription, note: note)
    }
    private func query() async -> ProviderQuotaSnapshot {
        let connection: Connection
        do { connection = try await openConnection() }
        catch {
            let status: SnapshotStatus
            switch error {
            case WorkBuddyChromeSession.Failure.keychain, WorkBuddyChromeSession.Failure.noSession: status = .authRequired
            case WorkBuddyChromeSession.Failure.database: status = .error
            default: status = .unavailable
            }
            return failure(status, dailyError(error))
        }
        do {
            let result = try await perform("get-user-resource-summary", connection: connection)
            let data = result.data
            switch result.status {
            case 401: return failure(.authRequired, unauthorizedNote)
            case 403: return failure(.error, "积分接口拒绝访问，请稍后重试")
            case 429:
                cooldownUntil = Date().addingTimeInterval(ClaudeSubscriptionUsage.retryDelay(retryAfter: result.headers["retry-after"]))
                return failure(.stale, "请求限流，稍后自动重试")
            case 200:
                guard let windows = Self.parseResponse(data) else { return failure(.unavailable, "积分响应格式变化，暂不可读") }
                return ProviderQuotaSnapshot(provider: .workBuddy, windows: windows, fetchedAt: Date(), status: .ok, source: sourceDescription)
            default: return failure(.error, "积分查询失败（\(result.status)）")
            }
        } catch { return failure(.error, dailyError(error)) }
    }
    private func openConnection() async throws -> Connection {
        if let cookieReader { return .website(try cookieReader()) }
        switch source {
        case .chrome: return try await Task.detached { .website(try WorkBuddyChromeSession.cookieHeader()) as Connection }.value
        case .desktop: return try await Task.detached { .desktop(try WorkBuddyDesktopBridge()) as Connection }.value
        }
    }
    private func perform(_ path: String, connection: Connection) async throws -> WorkBuddyDesktopBridge.Response {
        switch connection {
        case .desktop(let bridge):
            let nativePath = path == "get-user-resource-summary" ? "/billing/meter/" + path : "/v2/billing/meter/" + path
            return try await Task.detached { try bridge.request(nativePath) }.value
        case .website(let cookie):
            let (data, response) = try await session.data(for: Self.request(path: path, cookie: cookie))
            guard let http = response as? HTTPURLResponse, http.url?.host == "www.workbuddy.cn" else {
                throw DailyRequestError.message("积分响应异常")
            }
            var headers: [String: String] = [:]
            if let value = http.value(forHTTPHeaderField: "Retry-After") { headers["retry-after"] = value }
            return WorkBuddyDesktopBridge.Response(status: http.statusCode, headers: headers, data: data)
        }
    }
    private nonisolated static func request(path: String, cookie: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://www.workbuddy.cn/billing/meter/\(path)")!)
        request.httpShouldHandleCookies = false
        request.httpMethod = "POST"; request.httpBody = Data("{}".utf8); request.timeoutInterval = 20
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("zh", forHTTPHeaderField: "Accept-Language")
        request.setValue("web", forHTTPHeaderField: "X-Client-Platform")
        request.setValue("https://www.workbuddy.cn/profile/plans-usage", forHTTPHeaderField: "Referer")
        request.setValue("https://www.workbuddy.cn", forHTTPHeaderField: "Origin")
        // The website rejects a non-browser UA even with a valid session Cookie.
        request.setValue(WorkBuddyChromeSession.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    public func dailyCreditStatus() async -> DailyCreditStatus {
        do {
            return await queryDailyStatus(connection: try await openConnection())
        } catch { return DailyCreditStatus(.error, note: dailyError(error)) }
    }

    private func queryDailyStatus(connection: Connection) async -> DailyCreditStatus {
        do {
            let data = try await dailyRequest("checkin-activity-status", connection: connection)
            return Self.parseDailyStatus(data) ?? DailyCreditStatus(.error, note: "领取状态格式变化，请稍后重试")
        } catch { return DailyCreditStatus(.error, note: dailyError(error)) }
    }

    public func claimDailyCredit() async -> DailyCreditStatus {
        if let claimInFlight { return await claimInFlight.value }
        let task = Task { await self.claimOnce() }
        claimInFlight = task
        let result = await task.value
        claimInFlight = nil
        return result
    }

    private func claimOnce() async -> DailyCreditStatus {
        let connection: Connection
        do { connection = try await openConnection() }
        catch { return DailyCreditStatus(.error, note: dailyError(error)) }
        let status = await queryDailyStatus(connection: connection)
        guard status.state == .available else { return status }
        do {
            let data = try await dailyRequest("daily-checkin", connection: connection)
            if let result = Self.parseDailyClaim(data), result.state != .error { return result }
        } catch {
            // A timeout may occur after the server awarded credits. Confirm without resending the claim.
            let verified = await queryDailyStatus(connection: connection)
            if verified.state == .claimed { return verified }
            if case DailyRequestError.message(let note) = error { return DailyCreditStatus(.error, note: note) }
            return DailyCreditStatus(.error, note: "领取结果未确认，重试前会先核对是否已领")
        }
        let verified = await queryDailyStatus(connection: connection)
        return verified.state == .claimed ? verified : DailyCreditStatus(.error, note: "领取结果未确认，请稍后重试")
    }

    private func dailyRequest(_ path: String, connection: Connection) async throws -> Data {
        guard Date() >= cooldownUntil else { throw DailyRequestError.message("请求限流，请稍后重试") }
        let result = try await perform(path, connection: connection)
        if result.status == 429 {
            cooldownUntil = Date().addingTimeInterval(ClaudeSubscriptionUsage.retryDelay(retryAfter: result.headers["retry-after"]))
        }
        guard result.status == 200 else {
            throw DailyRequestError.message(result.status == 401 ? unauthorizedNote : "领取请求被拒绝（HTTP \(result.status)），请稍后重试")
        }
        return result.data
    }

    private func dailyError(_ error: Error) -> String {
        switch error {
        case WorkBuddyDesktopBridge.Failure.notRunning: return "请保持 WorkBuddy 客户端运行并登录；无需打开网页"
        case WorkBuddyDesktopBridge.Failure.authentication: return "WorkBuddy 账号已切换或连接失效，请重新刷新"
        case WorkBuddyDesktopBridge.Failure.untrusted: return "WorkBuddy 本机连接无法验证，需要检查客户端适配"
        case WorkBuddyDesktopBridge.Failure.protocolChanged: return "WorkBuddy 本机接口变化，需要更新适配器"
        case WorkBuddyDesktopBridge.Failure.connection: return "WorkBuddy 后台连接中断或超时，稍后自动重试"
        case WorkBuddyChromeSession.Failure.keychain: return "请在监控设置中点击「连接 WorkBuddy」，允许系统钥匙串访问"
        case WorkBuddyChromeSession.Failure.noSession: return "请在 Chrome 默认用户中登录 WorkBuddy 官网；登录后可关闭页面"
        case WorkBuddyChromeSession.Failure.database: return "Chrome 会话存储暂不可读，稍后自动重试"
        case DailyRequestError.message(let note): return note
        default: return "领取状态暂不可读，请检查网络后重试"
        }
    }
    private var unauthorizedNote: String {
        source == .chrome ? "WorkBuddy 网页请求未通过验证，请在 Chrome 打开用量页确认登录" : "WorkBuddy 客户端会话未通过验证，请检查客户端账号"
    }
    private enum DailyRequestError: Error { case message(String) }

    public nonisolated static func parseDailyStatus(_ data: Data) -> DailyCreditStatus? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], number(root["code"]) == 0,
              let body = root["data"] as? [String: Any], let active = boolean(body["active"]),
              let claimed = boolean(body["today_checked_in"]) else { return nil }
        guard active else { return DailyCreditStatus(.unavailable, note: "当前没有可领取的每日积分") }
        if claimed { return DailyCreditStatus(.claimed, credit: number(body["today_credit"])) }
        guard let credit = number(body["today_credit"]) ?? number(body["daily_credit"]), credit > 0 else { return nil }
        return DailyCreditStatus(.available, credit: credit)
    }

    public nonisolated static func parseDailyClaim(_ data: Data) -> DailyCreditStatus? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let code = number(root["code"]) else { return nil }
        switch code {
        case 1001: return DailyCreditStatus(.claimed, note: "今日已领取")
        case 1002: return DailyCreditStatus(.unavailable, note: "当前账号不符合领取条件")
        case 1003: return DailyCreditStatus(.unavailable, note: "积分活动已结束")
        case 0:
            guard let body = root["data"] as? [String: Any], let credit = number(body["credit"]), credit > 0 else { return nil }
            return DailyCreditStatus(.claimed, credit: credit, note: "领取成功，+\(credit.formatted()) 积分")
        default: return DailyCreditStatus(.error, note: "领取未成功，请稍后重试")
        }
    }

    private nonisolated static func boolean(_ value: Any?) -> Bool? {
        guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }
    public nonisolated static func parseResponse(_ data: Data) -> [QuotaWindow]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
              number(root["code"]) == 0, let body = root["data"] as? [String:Any],
              let packages = body["Packages"] as? [[String:Any]] else { return nil }
        var remaining = 0.0; var total = 0.0; var totalKnown = true
        for package in packages {
            guard let value = number(package["CycleRemainCapacity"]), value >= 0 else { return nil }
            remaining += value
            if let capacity = number(package["CycleTotalCapacity"]), capacity >= value { total += capacity }
            else { totalKnown = false }
        }
        guard remaining.isFinite, total.isFinite else { return nil }
        let percent = totalKnown && total > 0 ? (1 - remaining / total) * 100 : nil
        let formatter = NumberFormatter(); formatter.locale = Locale(identifier: "zh_CN")
        formatter.numberStyle = .decimal; formatter.maximumFractionDigits = 2
        guard let label = formatter.string(from: NSNumber(value:remaining)) else { return nil }
        return [QuotaWindow(name: "积分", usedPercent: percent, resetsAt: nil, remainingAmountText: label)]
    }
    private nonisolated static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber {
            guard CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
            return n.doubleValue
        }
        if let text = value as? String, let n = Double(text), n.isFinite { return n }
        return nil
    }
}

private final class WorkBuddyNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
