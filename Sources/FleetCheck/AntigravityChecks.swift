import FleetAdapters
import FleetCore
import Foundation

private final class AntigravityStub: URLProtocol {
    static var status = 200
    static var body = Data()
    static var summaryStatus = 200
    static var summaryBody = Data()
    static var count = 0
    static var paths: [String] = []
    static var schemes: [String] = []
    static var tlsError: URLError.Code?
    static var afterTLSFailure: (() -> Void)?
    static var validRequest = true
    static var afterResponse: (() -> Void)?
    static var afterSummaryResponse: (() -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.count += 1
        let isSummary = request.url?.lastPathComponent == "RetrieveUserQuotaSummary"
        Self.paths.append(request.url?.lastPathComponent ?? "")
        Self.schemes.append(request.url?.scheme ?? "")
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var data = Data(), buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(contentsOf: buffer.prefix(count))
            }
            body = data
        }
        Self.validRequest = Self.validRequest && request.url?.host == "127.0.0.1"
            && request.url?.path == "/exa.language_server_pb.LanguageServerService/\(isSummary ? "RetrieveUserQuotaSummary" : "GetUserStatus")"
            && request.httpMethod == "POST" && body == Data((isSummary ? "{\"request\":{},\"forceRefresh\":true}" : "{}").utf8)
            && request.value(forHTTPHeaderField: "x-codeium-csrf-token") == "OFFLINE_CSRF"
            && request.value(forHTTPHeaderField: "Authorization") == nil
        if request.url?.scheme == "https", let error = Self.tlsError {
            Self.afterTLSFailure?()
            client?.urlProtocol(self, didFailWithError: URLError(error))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: isSummary ? Self.summaryStatus : Self.status, httpVersion: nil,
                                       headerFields: ["Retry-After": "600"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: isSummary ? Self.summaryBody : Self.body)
        if isSummary { Self.afterSummaryResponse?() } else { Self.afterResponse?() }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

enum AntigravityChecks {
    static func run(check: (Bool, String) -> Void) async {
        let reset = "2026-11-23T18:19:13Z"
        func model(_ id: String, _ label: String, _ fraction: Any, _ date: String? = "2026-11-23T18:19:13Z") -> [String: Any] {
            var quota: [String: Any] = ["remainingFraction": fraction]
            if let date { quota["resetTime"] = date }
            return ["modelId": id, "label": label, "quotaInfo": quota]
        }
        let group: [String: Any] = ["alpha": ["displayName": "示例模型 A", "supportedThinkingLevels": [["thinkingSuffix": "low"], ["thinkingSuffix": "high"]]]]
        func payload(_ models: [[String: Any]], groups: [String: Any] = group) -> Data {
            try! JSONSerialization.data(withJSONObject: ["userStatus": ["cascadeModelConfigData": ["clientModelConfigs": models, "groupedModels": groups]]])
        }
        let models = [model("alpha-low", "示例模型 A (Low)", 0.25), model("alpha-high", "示例模型 A (High)", 0.25), model("beta", "示例模型 B", 1.0)]
        let sample = payload(models)
        let windows = AntigravityAdapter.parseResponse(sample)
        check(windows?.count == 2 && windows?.first?.name == "示例模型 A" && windows?.first?.usedPercent == 75,
              "Antigravity 按服务器声明合并相同档位额度")
        check(windows?.first?.resetsAt == ISO8601DateFormatter().date(from: reset), "Antigravity 保留官方重置时间")
        check(AntigravityAdapter.parseResponse(payload([model("a", "示例 A", 0)]))?.first?.usedPercent == 100,
              "Antigravity 保留明确的零剩余")
        check(windows?.last?.usedPercent == 0, "Antigravity 保留完整未用额度")
        let divergent = payload([model("alpha-low", "示例模型 A (Low)", 0.25), model("alpha-high", "示例模型 A (High)", 0.5)])
        check(AntigravityAdapter.parseResponse(divergent)?.count == 2, "Antigravity 档位额度不同不合并")
        let resets = payload([model("alpha-low", "示例模型 A (Low)", 0.25), model("alpha-high", "示例模型 A (High)", 0.25, "2026-11-30T18:19:13Z")])
        check(AntigravityAdapter.parseResponse(resets)?.count == 2, "Antigravity 重置时间不同不合并")
        check(AntigravityAdapter.parseResponse(payload([model("a", "示例 A", 0.5), model("b", "示例 B", 0.5)]))?.count == 2,
              "Antigravity 不按相同数值猜测共享额度池")
        var disabled: [String: Any] = ["modelId": "disabled", "label": "停用模型", "disabled": true, "quotaInfo": [:]]
        check(AntigravityAdapter.parseResponse(payload(models + [disabled]))?.count == 2, "Antigravity 忽略明确停用的模型")
        disabled.removeValue(forKey: "disabled")
        check(AntigravityAdapter.parseResponse(payload(models + [disabled])) == nil, "Antigravity 缺少额度不填成零")
        check(AntigravityAdapter.parseResponse(payload([model("a", "示例 A", true)])) == nil, "Antigravity 拒绝布尔值冒充额度")
        check([-0.1, 1.1].allSatisfy { AntigravityAdapter.parseResponse(payload([model("a", "示例 A", $0)])) == nil },
              "Antigravity 拒绝越界比例")
        check(AntigravityAdapter.parseResponse(payload([model("a", "示例 A", 0.5, "invalid")])) == nil,
              "Antigravity 拒绝非法重置时间")
        check(AntigravityAdapter.parseResponse(payload([model("a", "示例 A", 0.5, nil)]))?.first?.resetsAt == nil,
              "Antigravity 未提供重置时间时保留未知")
        check(AntigravityAdapter.parseResponse(payload([models[0], models[0]])) == nil, "Antigravity 拒绝重复模型")
        check(AntigravityAdapter.parseResponse(Data("{}".utf8)) == nil, "Antigravity 结构变化不伪造额度")
        let token = "00000000-0000-4000-8000-000000000001"
        var arguments = Data([2, 0, 0, 0])
        arguments.append(Data("/isolated/server\0\0/isolated/server\0--standalone\0UNRELATED=private\0ANTIGRAVITY_SERVER_CSRF_TOKEN=\(token)\0".utf8))
        check(AntigravityLocalService.csrfToken(fromProcessArguments: arguments) == token, "Antigravity 从进程环境提取现有身份")
        var duplicate = arguments; duplicate.append(Data("ANTIGRAVITY_SERVER_CSRF_TOKEN=\(token)\0".utf8))
        check(AntigravityLocalService.csrfToken(fromProcessArguments: duplicate) == nil, "Antigravity 拒绝歧义进程身份")
        var truncated = arguments; truncated.removeLast()
        check(AntigravityLocalService.csrfToken(fromProcessArguments: truncated) == nil, "Antigravity 拒绝截断进程环境")
        check(AntigravityLocalService.listenerPorts("p123\nn127.0.0.1:8000\nn[::1]:8001\nn*:8002\nn192.0.2.1:8003\np456\nn127.0.0.1:8004\n", pid: 123) == [8000, 8001],
              "Antigravity 仅接受指定进程的环回监听端口")
        check(Provider.taskProviders.contains(.antigravity), "Antigravity 按用户要求接入独立任务来源")

        func bucket(_ id: String, _ period: String, _ fraction: Any, date: String? = "2026-11-30T18:19:13Z") -> [String: Any] {
            var item: [String: Any] = ["bucketId": id, "window": period, "remainingFraction": fraction]
            if let date { item["resetTime"] = date }
            return item
        }
        func summary(_ groups: [[String: Any]]) -> Data {
            try! JSONSerialization.data(withJSONObject: ["response": ["groups": groups]])
        }
        let pools: [[String: Any]] = [
            ["displayName": "示例模型组 A", "description": "Models within this group: 示例轻量, 示例推理, 示例轻量", "buckets": [bucket("a-5h", "5h", 0.79, date: reset), bucket("a-week", "weekly", 0.94)]],
            ["displayName": "示例模型组 B", "buckets": [bucket("b-week", "weekly", 1.0), bucket("b-5h", "5h", 0.0, date: reset)]]
        ]
        let quotaSample = summary(pools), quotaGroups = AntigravityAdapter.parseQuotaSummary(quotaSample)
        check(quotaGroups?.count == 2 && quotaGroups?.first?.windows.map(\.name) == ["周", "5小时"], "Antigravity 保留服务声明模型组及独立双周期")
        check(quotaGroups?.first?.modelNames == ["示例轻量", "示例推理"] && quotaGroups?.last?.modelNames == nil,
              "Antigravity 只使用来源声明成员名单并按完整名称去重，缺说明不猜归属")
        let descriptions: [Any] = ["未知说明 示例轻量", "Models within this group:", "Models within this group: 示例轻量,", "Models within this group: 示例轻量\n示例推理", "Models within this group: " + String(repeating: "长", count: 101), 123]
        check(descriptions.allSatisfy { description in
            var pool = pools[0]; pool["description"] = description
            let parsed = AntigravityAdapter.parseQuotaSummary(summary([pool]))
            return parsed?.first?.modelNames == nil && parsed?.first?.windows.count == 2
        }, "Antigravity 未识别或异常成员说明不猜名称，也不丢弃有效额度")
        check(abs((quotaGroups?.first?.windows[0].usedPercent ?? -1) - 6) < 0.0001 && abs((quotaGroups?.first?.windows[1].usedPercent ?? -1) - 21) < 0.0001,
              "Antigravity 周额度不借用5小时比例")
        check(quotaGroups?.first?.windows[0].resetsAt == ISO8601DateFormatter().date(from: "2026-11-30T18:19:13Z") && quotaGroups?.first?.windows[1].resetsAt == ISO8601DateFormatter().date(from: reset),
              "Antigravity 周重置与5小时重置独立保留")
        check(quotaGroups?.last?.windows.map(\.usedPercent) == [0, 100], "Antigravity 汇总保留完整额度和明确用尽")
        func single(_ item: [String: Any]) -> Data { summary([["displayName": "示例组", "buckets": [item]]]) }
        check(AntigravityAdapter.parseQuotaSummary(single(bucket("a", "weekly", 0.5, date: nil)))?.first?.windows.first?.resetsAt == nil,
              "Antigravity 汇总缺重置不按当前时间推算")
        check(AntigravityAdapter.parseQuotaSummary(single(bucket("a", "weekly", true))) == nil && [-0.1, 1.1].allSatisfy { AntigravityAdapter.parseQuotaSummary(single(bucket("a", "weekly", $0))) == nil },
              "Antigravity 汇总拒绝布尔值及越界比例")
        var missing = bucket("a", "weekly", 0.5); missing.removeValue(forKey: "remainingFraction")
        check(AntigravityAdapter.parseQuotaSummary(single(missing)) == nil, "Antigravity 周额度缺值不补100%")
        check(AntigravityAdapter.parseQuotaSummary(single(bucket("a", "monthly", 0.5))) == nil && AntigravityAdapter.parseQuotaSummary(single(bucket("a", "weekly", 0.5, date: "invalid"))) == nil,
              "Antigravity 汇总不猜周期或非法日期")
        check(AntigravityAdapter.parseQuotaSummary(summary([pools[0], pools[0]])) == nil, "Antigravity 汇总拒绝重复模型组")
        check(AntigravityAdapter.parseQuotaSummary(summary([["displayName": "示例组", "buckets": [bucket("a", "weekly", 0.5), bucket("b", "weekly", 0.9)]]])) == nil,
              "Antigravity 汇总拒绝重复周期")
        var unavailable = bucket("disabled", "weekly", 0.5); unavailable["disabled"] = true
        check(AntigravityAdapter.parseQuotaSummary(summary([["displayName": "示例组", "buckets": [unavailable, bucket("a", "5h", 0.5)]]]))?.first?.windows.count == 1,
              "Antigravity 汇总忽略明确停用窗口，不添加不存在的周额度")
        check(AntigravityAdapter.parseQuotaSummary(Data("{}".utf8)) == nil, "Antigravity 汇总结构缺失报适配异常")
        let oldCache = try! JSONEncoder().encode(ProviderQuotaSnapshot(provider: .antigravity, windows: windows!, fetchedAt: Date(), status: .ok, source: "offline"))
        check((try? JSONDecoder().decode(ProviderQuotaSnapshot.self, from: oldCache))?.quotaGroups == nil, "Antigravity 旧缓存无双周期字段仍可读取")
        let oldGroupCache = Data("{\"name\":\"示例组\",\"windows\":[]}".utf8)
        check((try? JSONDecoder().decode(QuotaGroup.self, from: oldGroupCache))?.modelNames == nil,
              "Antigravity 旧组缓存无成员名单仍可读取")

        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [AntigravityStub.self]
        let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
        var current = true
        let adapter = AntigravityAdapter(session: session, connectionReader: {
            .init(ports: [8000], csrfToken: "OFFLINE_CSRF", isCurrent: { current })
        })
        AntigravityStub.status = 200; AntigravityStub.body = sample
        AntigravityStub.summaryBody = quotaSample
        let first = await adapter.fetchSnapshot()
        check(first.status == .ok && first.windows.count == 2 && first.quotaGroups == quotaGroups && AntigravityStub.validRequest && AntigravityStub.paths == ["GetUserStatus", "RetrieveUserQuotaSummary"],
              "Antigravity 只调用现有服务的只读额度接口")
        AntigravityStub.schemes = []; AntigravityStub.tlsError = .secureConnectionFailed
        let localHTTP = await adapter.fetchSnapshot()
        check(localHTTP.status == .ok && localHTTP.quotaGroups == quotaGroups && AntigravityStub.validRequest
              && AntigravityStub.schemes == ["https", "http", "http"],
              "Antigravity TLS握手失败后只对同一已核验监听使用HTTP，汇总复用协议")
        AntigravityStub.schemes = []; AntigravityStub.afterTLSFailure = { current = false }
        let switching = await adapter.fetchSnapshot()
        check(switching.status == .unavailable && AntigravityStub.schemes == ["https"],
              "Antigravity TLS失败时身份切换不发HTTP请求")
        current = true; AntigravityStub.afterTLSFailure = nil
        AntigravityStub.schemes = []; AntigravityStub.tlsError = .timedOut
        check(await adapter.fetchSnapshot().status == .error && AntigravityStub.schemes == ["https"],
              "Antigravity 网络超时不降级协议")
        AntigravityStub.tlsError = nil
        var missingModels = models
        missingModels[0]["quotaInfo"] = [:]
        let temporarilyMissing = payload(missingModels)
        AntigravityStub.body = temporarilyMissing; AntigravityStub.paths = []
        AntigravityStub.afterSummaryResponse = { AntigravityStub.body = sample }
        let recovered = await adapter.fetchSnapshot()
        check(recovered.status == .ok && recovered.windows == first.windows && recovered.quotaGroups == first.quotaGroups
              && AntigravityStub.paths == ["GetUserStatus", "RetrieveUserQuotaSummary", "GetUserStatus"],
              "Antigravity 已知模型额度字段暂缺时刷新汇总后只重读一次")
        AntigravityStub.afterSummaryResponse = nil
        AntigravityStub.body = temporarilyMissing; AntigravityStub.paths = []
        let stillMissing = await adapter.fetchSnapshot(), retainedMissing = stillMissing.preservingAvailableData(from: first)
        check(stillMissing.status == .unavailable && retainedMissing.windows == first.windows
              && retainedMissing.quotaGroups == first.quotaGroups && retainedMissing.fetchedAt == first.fetchedAt
              && AntigravityStub.paths == ["GetUserStatus", "RetrieveUserQuotaSummary", "GetUserStatus"],
              "Antigravity 重读后缺字段仍拒绝伪造额度并保留原始成功时间")
        AntigravityStub.body = sample
        let encoded = try! JSONEncoder().encode(first)
        check((try? JSONDecoder().decode(ProviderQuotaSnapshot.self, from: encoded))?.quotaGroups == quotaGroups, "Antigravity 双周期缓存可完整往返")
        AntigravityStub.summaryStatus = 403
        let summaryDenied = await adapter.fetchSnapshot(), retainedSummary = summaryDenied.preservingAvailableData(from: first)
        check(summaryDenied.status == .error && retainedSummary.quotaGroups == first.quotaGroups && retainedSummary.windows == first.windows && retainedSummary.fetchedAt == first.fetchedAt,
              "Antigravity 周查询失败保留完整旧数据及原始时间")
        AntigravityStub.summaryStatus = 404
        check(await adapter.fetchSnapshot().status == .unavailable, "Antigravity 周接口缺失不冒充完整新成功")
        AntigravityStub.summaryStatus = 401
        check(await adapter.fetchSnapshot().status == .authRequired, "Antigravity 周接口401区分验证失效")
        AntigravityStub.summaryStatus = 500
        check(await adapter.fetchSnapshot().status == .error, "Antigravity 周接口服务错误不误报登录")
        AntigravityStub.summaryStatus = 200; AntigravityStub.summaryBody = Data("{}".utf8)
        check(await adapter.fetchSnapshot().status == .unavailable, "Antigravity 周响应变化不伪造数值")
        AntigravityStub.summaryBody = quotaSample; AntigravityStub.afterSummaryResponse = { current = false }
        check(await adapter.fetchSnapshot().status == .unavailable, "Antigravity 周查询中身份切换拒绝全部结果")
        AntigravityStub.afterSummaryResponse = nil; current = true
        AntigravityStub.status = 403
        let denied = await adapter.fetchSnapshot(), retained = denied.preservingAvailableData(from: first)
        check(denied.status == .error && retained.windows == first.windows && retained.fetchedAt == first.fetchedAt,
              "Antigravity 403不误报登录，保留额度和原始时间")
        AntigravityStub.status = 401
        check(await adapter.fetchSnapshot().status == .authRequired, "Antigravity 401明确提示验证未通过")
        AntigravityStub.status = 500
        check(await adapter.fetchSnapshot().status == .error, "Antigravity 服务错误不误报登录")
        AntigravityStub.status = 200; AntigravityStub.body = Data("{}".utf8)
        check(await adapter.fetchSnapshot().status == .unavailable, "Antigravity 响应缺失标为适配异常")
        AntigravityStub.body = sample; AntigravityStub.afterResponse = { current = false }
        check(await adapter.fetchSnapshot().status == .unavailable, "Antigravity 查询中账号或进程切换拒绝旧结果")
        AntigravityStub.afterResponse = nil; current = true
        AntigravityStub.status = 429
        check(await adapter.fetchSnapshot().status == .stale, "Antigravity 429进入冷却")
        let requests = AntigravityStub.count; _ = await adapter.fetchSnapshot()
        check(AntigravityStub.count == requests, "Antigravity 冷却中不重复请求")
        AntigravityStub.status = 200; AntigravityStub.summaryStatus = 429
        let summaryLimited = AntigravityAdapter(session: session, connectionReader: { .init(ports: [8000], csrfToken: "OFFLINE_CSRF", isCurrent: { true }) })
        check(await summaryLimited.fetchSnapshot().status == .stale, "Antigravity 周接口429进入冷却")
        let summaryRequests = AntigravityStub.count; _ = await summaryLimited.fetchSnapshot()
        check(AntigravityStub.count == summaryRequests, "Antigravity 周限流冷却不重复请求")
        let closed = await AntigravityAdapter(session: session, connectionReader: { throw AntigravityReadError.appClosed }).fetchSnapshot()
        let permission = await AntigravityAdapter(session: session, connectionReader: { throw AntigravityReadError.permission }).fetchSnapshot()
        check(closed.status == .unavailable && closed.note?.contains("运行") == true && permission.status == .error,
              "Antigravity 区分App未运行与本机访问权限")
    }
}
