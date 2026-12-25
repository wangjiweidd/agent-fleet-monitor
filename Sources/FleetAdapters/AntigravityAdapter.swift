import FleetCore
import Foundation
import Security

/// Uses only the running desktop App's identity; no OAuth exchange or login-file writes.
public struct AntigravityAdapter: QuotaAdapter {
    public let provider: Provider = .antigravity
    public let sourceDescription = "antigravity-desktop-local"
    private let reader: () throws -> AntigravityConnection
    private let injectedSession: URLSession?
    private let state = AntigravityQueryState()

    public init(session: URLSession? = nil, connectionReader: (() throws -> AntigravityConnection)? = nil) {
        injectedSession = session; reader = connectionReader ?? AntigravityLocalService.discover
    }

    public func fetchSnapshot() async -> ProviderQuotaSnapshot {
        func snapshot(_ status: SnapshotStatus, _ note: String? = nil, windows: [QuotaWindow] = [], groups: [QuotaGroup]? = nil) -> ProviderQuotaSnapshot {
            .init(provider: provider, windows: windows, fetchedAt: Date(), status: status, source: sourceDescription, note: note, quotaGroups: groups)
        }
        if await state.isCoolingDown() { return snapshot(.stale, "Antigravity 查询限流，冷却后自动重试") }
        do {
            let connection = try await Task.detached { try reader() }.value
            guard connection.isCurrent(), !connection.ports.isEmpty,
                  connection.ports.allSatisfy({ (1...65535).contains($0) }) else { throw AntigravityReadError.identity }
            let delegate = AntigravityLocalTrust(connection: connection)
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil; config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.timeoutIntervalForRequest = 8; config.timeoutIntervalForResource = 20
            config.connectionProxyDictionary = ["HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0]
            let session = injectedSession ?? URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            defer { if injectedSession == nil { session.invalidateAndCancel() } }
            // lsof reports several listeners. Only one speaks the App's authenticated RPC.
            for port in connection.ports {
                guard connection.isCurrent() else { throw AntigravityReadError.identity }
                let url = URL(string: "https://127.0.0.1:\(port)/exa.language_server_pb.LanguageServerService/GetUserStatus")!
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
                request.httpMethod = "POST"; request.httpBody = Data("{}".utf8); request.httpShouldHandleCookies = false
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue("1", forHTTPHeaderField: "connect-protocol-version")
                request.setValue(connection.csrfToken, forHTTPHeaderField: "x-codeium-csrf-token")
                let result: (data: Data, response: URLResponse, url: URL)
                do { result = try await AntigravityLocalService.data(for: request, session: session, connection: connection) }
                catch let error as AntigravityReadError { throw error }
                catch { continue }
                guard connection.isCurrent() else { throw AntigravityReadError.identity }
                guard let http = result.response as? HTTPURLResponse, http.url == result.url else {
                    return snapshot(.error, "Antigravity 本机请求返回异常")
                }
                switch http.statusCode {
                case 200:
                    var windows = Self.parseResponse(result.data)
                    guard windows != nil || Self.hasModelConfiguration(result.data) else {
                        return snapshot(.unavailable, "Antigravity 额度响应格式变化，等待适配")
                    }
                    // This is the same summary used by the App's Models & Quota panel.
                    // Keep its weekly pools separate from the per-model next-reset values.
                    let summaryURL = result.url.deletingLastPathComponent().appendingPathComponent("RetrieveUserQuotaSummary")
                    var summaryRequest = request
                    summaryRequest.url = summaryURL
                    summaryRequest.httpBody = Data("{\"request\":{},\"forceRefresh\":true}".utf8)
                    guard connection.isCurrent() else { throw AntigravityReadError.identity }
                    let summaryResult: (data: Data, response: URLResponse, url: URL)
                    do { summaryResult = try await AntigravityLocalService.data(for: summaryRequest, session: session, connection: connection) }
                    catch let error as AntigravityReadError { throw error }
                    catch {
                        guard connection.isCurrent() else { throw AntigravityReadError.identity }
                        return snapshot(.error, "Antigravity 周额度查询暂不可达，稍后自动重试")
                    }
                    guard connection.isCurrent() else { throw AntigravityReadError.identity }
                    guard let summaryHTTP = summaryResult.response as? HTTPURLResponse, summaryHTTP.url == summaryResult.url else {
                        return snapshot(.error, "Antigravity 周额度请求返回异常")
                    }
                    switch summaryHTTP.statusCode {
                    case 200:
                        guard let groups = Self.parseQuotaSummary(summaryResult.0) else {
                            return snapshot(.unavailable, "Antigravity 周额度响应格式变化，等待适配")
                        }
                        if windows == nil {
                            // A known model list can briefly lack quota fields. Refresh the
                            // existing summary first, then reread the same verified service once.
                            var retryRequest = request
                            retryRequest.url = result.url
                            let retry = try await AntigravityLocalService.data(for: retryRequest, session: session, connection: connection)
                            guard let retryHTTP = retry.response as? HTTPURLResponse, retryHTTP.url == retry.url else {
                                return snapshot(.error, "Antigravity 重读请求返回异常")
                            }
                            switch retryHTTP.statusCode {
                            case 200: windows = Self.parseResponse(retry.data)
                            case 401: return snapshot(.authRequired, "Antigravity 重读请求未通过验证，请检查 App 登录")
                            case 403: return snapshot(.error, "Antigravity 重读请求被拒绝（HTTP 403），稍后自动重试")
                            case 429:
                                await state.coolDown(GeminiAdapter.retryDelay(retryHTTP.value(forHTTPHeaderField: "Retry-After")))
                                return snapshot(.stale, "Antigravity 查询限流，冷却后自动重试")
                            default: return snapshot(.error, "Antigravity 重读接口返回 HTTP \(retryHTTP.statusCode)")
                            }
                        }
                        guard let windows else {
                            return snapshot(.unavailable, "Antigravity 额度字段异常，重读后仍不可用")
                        }
                        return snapshot(.ok, windows: windows, groups: groups)
                    case 401: return snapshot(.authRequired, "Antigravity 周额度请求未通过验证，请检查 App 登录")
                    case 403: return snapshot(.error, "Antigravity 周额度请求被拒绝（HTTP 403），稍后自动重试")
                    case 429:
                        await state.coolDown(GeminiAdapter.retryDelay(summaryHTTP.value(forHTTPHeaderField: "Retry-After")))
                        return snapshot(.stale, "Antigravity 周额度查询限流，冷却后自动重试")
                    case 404: return snapshot(.unavailable, "Antigravity 周额度接口格式变化，等待适配")
                    default: return snapshot(.error, "Antigravity 周额度接口返回 HTTP \(summaryHTTP.statusCode)")
                    }
                case 401: return snapshot(.authRequired, "Antigravity 本机请求未通过验证，请检查 App 登录")
                case 403: return snapshot(.error, "Antigravity 请求被拒绝（HTTP 403），稍后自动重试")
                case 429:
                    await state.coolDown(GeminiAdapter.retryDelay(http.value(forHTTPHeaderField: "Retry-After")))
                    return snapshot(.stale, "Antigravity 查询限流，冷却后自动重试")
                case 404: continue
                default: return snapshot(.error, "Antigravity 额度接口返回 HTTP \(http.statusCode)")
                }
            }
            return snapshot(.error, "Antigravity 本机服务暂不可达，稍后自动重试")
        } catch let error as AntigravityReadError {
            switch error {
            case .appClosed: return snapshot(.unavailable, "请保持 Antigravity App 运行，额度将在后台自动读取")
            case .permission: return snapshot(.error, "无法读取 Antigravity 本机服务身份，请检查本机访问权限")
            case .identity: return snapshot(.unavailable, "Antigravity 账号或后台服务正在切换，稍后自动重试")
            case .format: return snapshot(.unavailable, "Antigravity 本机服务格式变化，等待适配")
            }
        } catch { return snapshot(.error, "Antigravity \(QuotaNetwork.failureNote(error))") }
    }

    private static func hasModelConfiguration(_ data: Data) -> Bool {
        guard data.count <= 2_000_000, let root = JSONHelpers.dictionary(from: data),
              let user = root["userStatus"] as? [String: Any],
              let config = user["cascadeModelConfigData"] as? [String: Any],
              let models = config["clientModelConfigs"] as? [[String: Any]] else { return false }
        return !models.isEmpty && models.count <= 256
    }

    /// Combine only server-declared thinking variants whose quota and reset are identical.
    /// Equal quota values on unrelated models do not establish a shared pool.
    public static func parseResponse(_ data: Data) -> [QuotaWindow]? {
        guard data.count <= 2_000_000, let root = JSONHelpers.dictionary(from: data),
              let user = root["userStatus"] as? [String: Any],
              let config = user["cascadeModelConfigData"] as? [String: Any],
              let models = config["clientModelConfigs"] as? [[String: Any]], !models.isEmpty, models.count <= 256 else { return nil }
        let groups = config["groupedModels"] as? [String: [String: Any]] ?? [:]
        var values: [(id: String, window: QuotaWindow, group: String?)] = []
        var ids = Set<String>(), names = Set<String>()
        for model in models {
            if let disabled = model["disabled"] {
                guard let value = disabled as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
                if value.boolValue { continue }
            }
            guard let id = model["modelId"] as? String, !id.isEmpty, id.count <= 160, ids.insert(id).inserted,
                  let label = model["label"] as? String, !label.isEmpty, label.count <= 100,
                  !label.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                  names.insert(label).inserted, let quota = model["quotaInfo"] as? [String: Any],
                  let number = quota["remainingFraction"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite, (0...1).contains(number.doubleValue) else { return nil }
            var reset: Date?
            if let raw = quota["resetTime"] {
                guard let text = raw as? String, let date = parseDate(text) else { return nil }
                reset = date
            }
            let matching = groups.keys.filter { key in
                guard let levels = groups[key]?["supportedThinkingLevels"] as? [[String: Any]] else { return false }
                return levels.contains { ($0["thinkingSuffix"] as? String).map { id == key + "-" + $0 } ?? false }
            }
            guard matching.count <= 1 else { return nil }
            values.append((id, .init(name: label, usedPercent: (1 - number.doubleValue) * 100, resetsAt: reset), matching.first))
        }
        guard !values.isEmpty else { return nil }
        var windows: [QuotaWindow] = [], consumed = Set<String>()
        for value in values {
            if consumed.contains(value.id) { continue }
            if let key = value.group, let name = groups[key]?["displayName"] as? String,
               !name.isEmpty, name.count <= 100, !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                let peers = values.filter { $0.group == key }
                if peers.count > 1 && peers.allSatisfy({ $0.window.usedPercent == value.window.usedPercent && $0.window.resetsAt == value.window.resetsAt }) {
                    windows.append(.init(name: name, usedPercent: value.window.usedPercent, resetsAt: value.window.resetsAt))
                    consumed.formUnion(peers.map(\.id)); continue
                }
            }
            windows.append(value.window); consumed.insert(value.id)
        }
        guard Set(windows.map(\.name)).count == windows.count else { return nil }
        return windows
    }

    /// Parse only the source-declared pools and periods; no model-name or numeric inference.
    public static func parseQuotaSummary(_ data: Data) -> [QuotaGroup]? {
        guard data.count <= 2_000_000, let root = JSONHelpers.dictionary(from: data),
              let response = root["response"] as? [String: Any],
              let groups = response["groups"] as? [[String: Any]], !groups.isEmpty, groups.count <= 32 else { return nil }
        // Do not silently discard an unfamiliar additional pool outside the declared groups.
        if let buckets = response["buckets"], (buckets as? [Any])?.isEmpty != true { return nil }
        var result: [QuotaGroup] = [], names = Set<String>(), ids = Set<String>()
        func validLabel(_ value: String, limit: Int) -> Bool {
            !value.isEmpty && value.count <= limit && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        }
        for group in groups {
            guard let name = group["displayName"] as? String, validLabel(name, limit: 100), names.insert(name).inserted,
                  let buckets = group["buckets"] as? [[String: Any]], !buckets.isEmpty, buckets.count <= 16 else { return nil }
            var windows: [QuotaWindow] = [], periods = Set<String>()
            for bucket in buckets {
                if let disabled = bucket["disabled"] {
                    guard let flag = disabled as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else { return nil }
                    if flag.boolValue { continue }
                }
                guard let id = bucket["bucketId"] as? String, validLabel(id, limit: 160), ids.insert(id).inserted,
                      let period = bucket["window"] as? String, ["weekly", "5h"].contains(period), periods.insert(period).inserted,
                      let fraction = bucket["remainingFraction"] as? NSNumber, CFGetTypeID(fraction) != CFBooleanGetTypeID(),
                      fraction.doubleValue.isFinite, (0...1).contains(fraction.doubleValue), bucket["remainingAmount"] == nil else { return nil }
                var reset: Date?
                if let raw = bucket["resetTime"] {
                    guard let text = raw as? String, let date = parseDate(text) else { return nil }
                    reset = date
                }
                windows.append(.init(name: period == "weekly" ? "周" : "5小时", usedPercent: (1 - fraction.doubleValue) * 100, resetsAt: reset))
            }
            if !windows.isEmpty {
                windows.sort { $0.name == "周" && $1.name != "周" }
                result.append(.init(name: name, windows: windows, modelNames: declaredModelNames(group["description"])))
            }
        }
        return result.isEmpty ? nil : result
    }

    /// The App supplies an explicit member list in its group description.
    /// Unrecognized prose is not a model mapping and never invalidates valid quotas.
    private static func declaredModelNames(_ value: Any?) -> [String]? {
        let prefix = "Models within this group:"
        guard let description = value as? String, description.count <= 32_768,
              description.hasPrefix(prefix),
              !description.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        let names = description.dropFirst(prefix.count).split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard !names.isEmpty, names.count <= 256, names.allSatisfy({ !$0.isEmpty && $0.count <= 100 }) else { return nil }
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    private static func parseDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}

private actor AntigravityQueryState {
    private var until = Date.distantPast
    func isCoolingDown() -> Bool { Date() < until }
    func coolDown(_ delay: TimeInterval) { until = Date().addingTimeInterval(delay) }
}

/// The exception to certificate trust is restricted to listeners owned by this verified App service.
private final class AntigravityLocalTrust: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    let connection: AntigravityConnection
    init(connection: AntigravityConnection) { self.connection = connection }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host == "127.0.0.1", connection.ports.contains(space.port), connection.isCurrent(),
              let trust = space.serverTrust else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
