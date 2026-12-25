import Foundation
import FleetCore

actor MuseSubscriptionUsage {
    static let shared = MuseSubscriptionUsage()
    private var inFlight: Task<Outcome, Never>?
    /// Discovery crawls up to 600 frontend chunks; after a miss, wait before crawling again.
    private var discoveryRetryAt = Date.distantPast
    static let discoveryCooldown: TimeInterval = 60 * 60

    private struct Outcome {
        let snapshot: ProviderQuotaSnapshot
        var discoveryFailed = false
    }

    func fetchSnapshot() async -> ProviderQuotaSnapshot {
        if let inFlight { return await inFlight.value.snapshot }
        let canDiscover = Date() >= discoveryRetryAt
        let task = Task { await Self.request(canDiscover: canDiscover) }
        inFlight = task
        let result = await task.value
        inFlight = nil
        if result.discoveryFailed { discoveryRetryAt = Date().addingTimeInterval(Self.discoveryCooldown) }
        else if result.snapshot.status == .ok { discoveryRetryAt = .distantPast }
        return result.snapshot
    }

    private static func failure(_ status: SnapshotStatus, _ note: String) -> ProviderQuotaSnapshot {
        ProviderQuotaSnapshot(provider: .muse, windows: [], fetchedAt: Date(),
                              status: status, source: "muse-subscription-api", note: note)
    }

    private static func request(canDiscover: Bool) async -> Outcome {
        var discoveryFailed = false
        let snapshot = await query(canDiscover: canDiscover) { discoveryFailed = true }
        return Outcome(snapshot: snapshot, discoveryFailed: discoveryFailed)
    }

    private static func query(canDiscover: Bool, onDiscoveryMiss: () -> Void) async -> ProviderQuotaSnapshot {
        let cookie: String
        do { cookie = try await Task.detached { try MuseChromeSession.cookieHeader() }.value }
        catch MuseChromeSession.Failure.keychain {
            return failure(.authRequired, "请在监控设置中点击「连接 Muse」，允许系统钥匙串访问")
        } catch MuseChromeSession.Failure.noSession {
            return failure(.authRequired, "请在 Chrome 默认用户中登录 muse.ai；登录后可关闭页面")
        } catch {
            // Cookie database unreadable (e.g. locked by Chrome) is not a signed-out session.
            return failure(.error, "Chrome 会话存储暂不可读，稍后自动重试")
        }
        // Cache the deployed action identifier; rediscover it once if Muse replaces its frontend.
        var request = URLRequest(url: URL(string: "https://muse.ai/subscriptions")!)
        request.httpMethod = "POST"
        request.httpBody = Data(#"[{"includeAgreement":false}]"#.utf8)
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue("https://muse.ai", forHTTPHeaderField: "Origin")
        request.setValue("https://muse.ai/subscriptions", forHTTPHeaderField: "Referer")
        request.setValue("same-origin", forHTTPHeaderField: "Sec-Fetch-Site")
        request.setValue("cors", forHTTPHeaderField: "Sec-Fetch-Mode")
        request.setValue("empty", forHTTPHeaderField: "Sec-Fetch-Dest")
        request.setValue("text/x-component", forHTTPHeaderField: "Accept")
        request.setValue("text/plain;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        let actionKey = "museSubscriptionActionID"
        let cachedAction = UserDefaults.standard.string(forKey: actionKey)
        request.setValue(cachedAction, forHTTPHeaderField: "Next-Action")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration, delegate: MuseNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            if cachedAction == nil {
                guard canDiscover else { return failure(.unavailable, "Muse 用量接口暂未找到，稍后自动重试") }
                let action = try await MuseActionDiscovery.discover(cookie: cookie, session: session)
                request.setValue(action, forHTTPHeaderField: "Next-Action")
            }
            var (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse,
               http.statusCode == 404 || http.value(forHTTPHeaderField: "x-nextjs-action-not-found") != nil {
                UserDefaults.standard.removeObject(forKey: actionKey)
                guard canDiscover else { return failure(.unavailable, "Muse 用量接口暂未找到，稍后自动重试") }
                let action = try await MuseActionDiscovery.discover(cookie: cookie, session: session)
                request.setValue(action, forHTTPHeaderField: "Next-Action")
                (data, response) = try await session.data(for: request)
            }
            guard let http = response as? HTTPURLResponse else { return failure(.error, "Muse 响应不可读") }
            if http.statusCode == 401 {
                return failure(.authRequired, "Muse 网页会话已失效，请在 Chrome 中重新登录 muse.ai")
            }
            if http.statusCode == 403 {
                return failure(.error, "Muse 用量请求被拒绝（HTTP 403），稍后自动重试")
            }
            guard http.statusCode == 200 else {
                return failure(.error, http.statusCode == 429 ? "Muse 查询频率受限，稍后自动重试" : "Muse 后台查询失败（HTTP \(http.statusCode)）")
            }
            guard let windows = parseResponse(data) else {
                return failure(.unavailable, "Muse 后台用量格式已变化，需要更新适配器")
            }
            UserDefaults.standard.set(request.value(forHTTPHeaderField: "Next-Action"), forKey: actionKey)
            return ProviderQuotaSnapshot(provider: .muse, windows: windows, fetchedAt: Date(),
                                         status: .ok, source: "muse-subscription-api")
        } catch let error as MuseActionDiscovery.Failure {
            switch error {
            case .http(401):
                return failure(.authRequired, "Muse 网页会话已失效，请在 Chrome 中重新登录 muse.ai")
            case .http(403):
                return failure(.error, "Muse 用量请求被拒绝（HTTP 403），稍后自动重试")
            case .http(429):
                return failure(.error, "Muse 查询频率受限，稍后自动重试")
            case .http(let status):
                return failure(.error, "Muse 后台查询失败（HTTP \(status)）")
            case .invalidResponse:
                return failure(.error, "Muse 响应不可读")
            case .notFound:
                onDiscoveryMiss()
                return failure(.unavailable, "Muse 用量接口暂未找到，稍后自动重试")
            }
        } catch {
            return failure(.error, "Muse 后台连接失败，稍后自动重试")
        }
    }

    /// Parse the JSON record from the Next.js action stream. Never interpret errors as zero usage.
    static func parseResponse(_ data: Data) -> [QuotaWindow]? {
        guard data.count < 1_000_000, let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":"),
                  let json = String(line[line.index(after: colon)...]).data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
                  root["success"] as? Bool == true,
                  let subscription = root["subscription"] as? [String: Any],
                  let usage = subscription["usage"] as? [String: Any],
                  usage["state"] as? String == "METERED",
                  let percent = number(usage["percentUsed"]),
                  MuseAdapter.validPercent(percent) != nil else { continue }
            let reset = number(usage["resetsAt"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            var result = [QuotaWindow(name: "周额度", usedPercent: percent, resetsAt: reset)]
            let label = subscription["topupRowValueLabel"] as? String ?? ""
            let amount = MuseAdapter.remainingTokens(in: "additional usage " + label)
            if let balance = number(subscription["topupBalance"]), balance >= 0,
               let total = number(subscription["topupTotal"]), total > 0, balance <= total {
                // These balances are billing units, not token counts. Use the server's token label.
                result.append(QuotaWindow(name: "额外额度", usedPercent: (total - balance) / total * 100,
                                          resetsAt: nil, remainingAmountText: amount))
            } else if let amount {
                result.append(QuotaWindow(name: "额外额度", usedPercent: nil, resetsAt: nil, remainingAmountText: amount))
            }
            return result
        }
        return nil
    }

    private static func number(_ value: Any?) -> Double? {
        guard let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue.isFinite else { return nil }
        return value.doubleValue
    }
}

private final class MuseNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // Do not forward Muse's cookies to authentication redirects or other hosts.
        completionHandler(nil)
    }
}
