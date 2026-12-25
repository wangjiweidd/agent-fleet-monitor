import Foundation
import FleetAdapters
import FleetCore

/// 不依赖 Xcode/XCTest 的离线检查。所有数据与网络响应都由本进程构造。
private final class StubURLProtocol: URLProtocol {
    static var responseStatus = 200
    static var responseBody = Data()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let response = HTTPURLResponse(
                url: url, statusCode: Self.responseStatus, httpVersion: nil, headerFields: nil
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.responseBody)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@main
private enum FleetCheck {
    static func main() async {
        var failures: [String] = []
        func check(_ condition: @autoclosure () -> Bool, _ name: String) {
            if condition() {
                print("✓ \(name)")
            } else {
                print("✗ \(name)")
                failures.append(name)
            }
        }

        await QwenWorkChecks.run { condition, name in check(condition, name) }
        await GeminiChecks.run { condition, name in check(condition, name) }
        await GeminiTaskChecks.run { condition, name in check(condition, name) }
        await AntigravityChecks.run { condition, name in check(condition, name) }
        await AntigravityTaskChecks.run { condition, name in check(condition, name) }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fleet-check-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }

            let sampledAt = Date(timeIntervalSince1970: 1_700_000_000)
            // Volatile override only: source selection checks never read cookies or alter user preferences.
            let savedArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            defer { UserDefaults.standard.setVolatileDomain(savedArguments, forName: UserDefaults.argumentDomain) }
            var arguments = savedArguments; arguments["museUseWebSession"] = false
            UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
            let nativeMuse = await MuseAdapter().fetchSnapshot()
            check(nativeMuse.status == .unavailable && nativeMuse.windows.isEmpty && nativeMuse.source == "muse-desktop-pending",
                  "Muse 客户端未接入时不访问 Chrome 或伪造额度")
            let previousMuse = ProviderQuotaSnapshot(provider: .muse,
                windows: [QuotaWindow(name: "周额度", usedPercent: 16, resetsAt: nil)], fetchedAt: sampledAt,
                status: .ok, source: "fixture")
            check(nativeMuse.preservingAvailableData(from: previousMuse).fetchedAt == sampledAt,
                  "Muse 未接入时保留历史额度原始时间")
            arguments["museUseWebSession"] = true
            UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
            check(MuseAdapter().sourceDescription == "muse-subscription-api", "Muse 网页方案需主动启用")
            let claudeFile = directory.appendingPathComponent("claude.json")
            let claudeJSON = """
                {"samples":[{"t":1700000000000,"u":{"fh":24,"sd":61}}]}
                """
            try claudeJSON.write(to: claudeFile, atomically: true, encoding: .utf8)
            let claude = await ClaudeAdapter(historyURL: claudeFile).fetchSnapshot()
            check(claude.status == .stale, "Claude 旧采样标为过期")
            check(claude.fetchedAt == sampledAt, "Claude 显示实际采样时间")
            check(claude.remainingPercent(for: "5小时") == 76, "Claude 剩余额度计算")

            let subscriptionJSON = Data("""
                {"five_hour":{"utilization":23,"resets_at":"2026-10-02T22:00:00Z"},"seven_day":{"utilization":84,"resets_at":"2026-10-04T02:00:00.000Z"}}
                """.utf8)
            let subscription = ClaudeSubscriptionUsage.parse(subscriptionJSON)
            check(subscription?.fiveHour == 23, "Claude 订阅 5 小时用量解析")
            check(subscription?.sevenDay == 84, "Claude 订阅周用量解析")
            check(subscription?.fiveHourReset != nil && subscription?.sevenDayReset != nil,
                  "Claude 订阅重置时间解析")

            check(ClaudeSubscriptionUsage.retryDelay(retryAfter: nil) == 900,
                  "Claude 限流默认暂停 15 分钟")
            check(ClaudeSubscriptionUsage.retryDelay(retryAfter: "1800") == 1800,
                  "Claude 遵守更长的 Retry-After")
            check(ClaudeSubscriptionUsage.retryDelay(retryAfter: "60") == 900,
                  "Claude 手动刷新不能缩短冷却")
            check(ClaudeSubscriptionUsage.retryDelay(retryAfter: "Tue, 14 Nov 2023 23:13:20 GMT", now: sampledAt) == 3600,
                  "Claude 支持日期形式的 Retry-After")
            let claudeFailure = ProviderQuotaSnapshot(provider: .claude, windows: [], fetchedAt: Date(),
                status: .stale, source: "claude-subscription", note: "接口限流")
                .preservingAvailableData(from: claude)
            check(claudeFailure.fetchedAt == claude.fetchedAt && claudeFailure.windows == claude.windows,
                  "Claude 限流保留原始额度与时间")

            check(MuseAdapter.validPercent(18) == 18, "Muse 保留界面百分比口径")
            check(MuseAdapter.validPercent(.nan) == nil && MuseAdapter.validPercent(101) == nil,
                  "Muse 非法用量不伪造额度")
            check(MuseAdapter.isWeeklyPlan("免费版") && MuseAdapter.isWeeklyPlan("Free"),
                  "Muse 识别中英文周套餐")
            check(!MuseAdapter.isWeeklyPlan("额外的使用额度") && !MuseAdapter.isWeeklyPlan("Extra Pro"),
                  "Muse 额外额度不误作周额度")

            check(MuseAdapter.remainingTokens(in: "额外的使用额度 从不过期 已使用 0%（剩余 100\u{00a0}亿个词元）") == "100 亿 token",
                  "Muse 提取额外额度的真实 token 数")
            check(MuseAdapter.remainingTokens(in: "额外的使用额度 已使用 0%") == nil,
                  "Muse 不从百分比推算 token 数")
            check(MuseAdapter.remainingTokens(in: "额外的使用额度 剩余 0 个词元") == "0 token",
                  "Muse 保留真实零余额")
            let oldWindow = try JSONDecoder().decode(QuotaWindow.self, from: Data("{\"name\":\"周额度\",\"usedPercent\":18}".utf8))
            check(oldWindow.remainingAmountText == nil, "旧额度缓存兼容新增数量字段")

            check(MuseAdapter.remainingTokens(inFragments: ["额外的使用额度", "从不过期", "已使用", "0%（剩余", "100", "亿个词元）"]) == "100 亿 token",
                  "Muse 合并分散的辅助功能文本读取数量")
            check(MuseAdapter.remainingTokens(inFragments: ["额外的使用额度", "剩余", "95.6", "亿", "个", "词元"]) == "95.6 亿 token",
                  "Muse 支持单位分散与余额变化")

            let museStream = Data("""
                0:{"a":"test"}
                1:{"success":true,"subscription":{"usage":{"state":"METERED","percentUsed":18,"resetsAt":1791514626},"topupBalance":400000000,"topupTotal":400000000,"topupRowValueLabel":"已使用 0%（剩余 100 亿个词元）"}}
                """.utf8)
            let muse = MuseAdapter.parseResponse(museStream)
            check(muse?.first?.usedPercent == 18, "Muse 后台流读取周用量")
            check(muse?.first?.resetsAt == Date(timeIntervalSince1970: 1791514626), "Muse 使用后台重置时间")
            check(muse?.last?.remainingAmountText == "100 亿 token", "Muse 使用官方 token 标签而非计费单位")
            check(muse?.last?.usedPercent == 0, "Muse 额外额度按余额计算百分比")
            check(MuseAdapter.parseResponse(Data(#"1:{"success":false,"error":"Forbidden"}"#.utf8)) == nil,
                  "Muse 登录失败不伪造零消耗")
            check(MuseAdapter.parseResponse(Data(#"1:{"success":true,"subscription":{"usage":{"state":"METERED","percentUsed":true}}}"#.utf8)) == nil,
                  "Muse 拒绝布尔值冒充用量")
            check(MuseAdapter.parseResponse(Data(#"1:{"success":true,"subscription":{"usage":{"state":"METERED","percentUsed":101}}}"#.utf8)) == nil,
                  "Muse 拒绝超范围用量")
            check(MuseAdapter.parseResponse(Data("<html>login</html>".utf8)) == nil, "Muse 登录页面不能当额度")

            let desktopQuota = Data(#"{"five_hour":{"utilization":3},"seven_day":{"utilization":92}}"#.utf8)
            check(ClaudeDesktopUsage.responseStatus(200, data: desktopQuota) == .ok,
                  "Claude App 会话可读取周和 5 小时额度")
            check(ClaudeDesktopUsage.responseStatus(401, data: Data()) == .authRequired,
                  "Claude App 确认登录失效才提示登录")
            check(ClaudeDesktopUsage.responseStatus(403, data: Data()) == .error,
                  "Claude App 请求拒绝不误报退出登录")
            check(ClaudeDesktopUsage.responseStatus(429, data: Data()) == .stale,
                  "Claude App 限流保留旧额度")
            check(ClaudeDesktopUsage.responseStatus(200, data: Data("<html>login</html>".utf8)) == .error,
                  "Claude App 网页响应不伪造额度")

            let currentAction = "1234567890abcdef1234567890abcdef12345678ab"
            let actionSource = "(0,l.createServerReference)(\"\(currentAction)\",l.callServer,void 0,l.findSourceMapURL,\"fetchSubscriptionAction\")"
            check(MuseAdapter.subscriptionActionID(in: actionSource) == currentAction,
                  "Muse 从当前网页发现额度查询标识")
            check(MuseAdapter.subscriptionActionID(in: actionSource.replacingOccurrences(of: "fetchSubscriptionAction", with: "cancelSubscriptionAction")) == nil,
                  "Muse 只识别只读额度操作")
            check(MuseAdapter.frontendAssetPaths(in: #"src="/_next/static/chunks/current_123.js?dpl=abc" static/chunks/nested-456.js https://evil.example/api/token"#)
                    == ["/_next/static/chunks/current_123.js", "/_next/static/chunks/nested-456.js"],
                  "Muse 发现资源时仅提取前端静态脚本路径")
            check(MuseAdapter.frontendAssetPaths(in: #"src="/_next/static/immutable/chunks/current_123.js?dpl=abc" static/immutable/chunks/nested-456.js static/immutable/../api/token.js"#)
                    == ["/_next/static/immutable/chunks/current_123.js", "/_next/static/immutable/chunks/nested-456.js"],
                  "Muse 兼容新 immutable 脚本目录且不越出静态资源边界")

            let credits = WorkBuddyAdapter.parseResponse(Data(#"{"code":0,"data":{"Packages":[{"CycleRemainCapacity":"825.25","CycleTotalCapacity":"1000"},{"CycleRemainCapacity":50,"CycleTotalCapacity":100}]}}"#.utf8))
            check(credits?.first?.remainingAmountText == "875.25", "WorkBuddy 汇总积分保留小数")
            check(abs((credits?.first?.usedPercent ?? -1) - (1 - 875.25 / 1100) * 100) < 0.001, "WorkBuddy 仅用已知总量计算比例")
            let zeroCredits = WorkBuddyAdapter.parseResponse(Data(#"{"code":0,"data":{"Packages":[]}}"#.utf8))
            check(zeroCredits?.first?.remainingAmountText == "0" && zeroCredits?.first?.usedPercent == nil, "WorkBuddy 空资源包为零积分但不伪造比例")
            let unknownTotal = WorkBuddyAdapter.parseResponse(Data(#"{"code":0,"data":{"Packages":[{"CycleRemainCapacity":10}]}}"#.utf8))
            check(unknownTotal?.first?.remainingAmountText == "10" && unknownTotal?.first?.usedPercent == nil, "WorkBuddy 缺总量只显示积分")
            check(WorkBuddyAdapter.parseResponse(Data(#"{"code":0,"data":{"Packages":[{"CycleRemainCapacity":true}]}}"#.utf8)) == nil, "WorkBuddy 拒绝布尔值冒充积分")
            check(WorkBuddyAdapter.parseResponse(Data(#"{"code":0,"data":{"Packages":[{"CycleRemainCapacity":-1}]}}"#.utf8)) == nil, "WorkBuddy 拒绝负积分")
            check(WorkBuddyAdapter.parseResponse(Data(#"{"code":0,"data":{}}"#.utf8)) == nil, "WorkBuddy 缺资源包不伪造零积分")
            check(WorkBuddyAdapter.parseResponse(Data(#"{"code":401,"data":{"Packages":[]}}"#.utf8)) == nil, "WorkBuddy 业务失败不显示余额")

            let authFile = directory.appendingPathComponent("auth.json")
            let grok = GrokBotAdapter.parse(Data("""
                {"usagePercent":0.323065,"nextResetTimestampUtc":"2026-10-06T09:19:20Z"}
                """.utf8))
            check(grok?.usedPercent == 0.323065, "Grok Bot 保留接口百分比口径")
            check(grok?.resetsAt != nil, "Grok Bot 周额度重置时间解析")
            check(GrokBotAdapter.parse(Data("{}".utf8)) == nil, "Grok Bot 缺失用量不会伪造零消耗")
            check(GrokBotAdapter.parse(Data("{\"usagePercent\":12,\"usesPooledEnterpriseAllowance\":true}".utf8)) == nil,
                  "Grok Bot 团队共享额度不误作个人额度")
            let missingGrok = await GrokBotAdapter(secretsURL: directory.appendingPathComponent("missing.json")).fetchSnapshot()
            check(missingGrok.status == .authRequired && missingGrok.windows.isEmpty,
                  "Grok Bot 未登录时不请求网络或伪造额度")


            try "{\"tokens\":{\"access_token\":\"TEST_ONLY_TOKEN\"}}"
                .write(to: authFile, atomically: true, encoding: .utf8)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [StubURLProtocol.self]
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            StubURLProtocol.responseStatus = 200
            StubURLProtocol.responseBody = Data(#"{"code":0,"data":{"Packages":[{"CycleRemainCapacity":825,"CycleTotalCapacity":1000}]}}"#.utf8)
            let workBuddyAdapter = WorkBuddyAdapter(session: session, cookieReader: { "session=TEST_ONLY" })
            check(workBuddyAdapter.sourceDescription == "workbuddy-web-credits", "WorkBuddy 默认明确使用网页会话")
            check(WorkBuddyAdapter(source: .desktop).sourceDescription == "workbuddy-desktop-credits", "WorkBuddy 客户端来源仅显式选择")
            let workBuddy = await workBuddyAdapter.fetchSnapshot()
            check(workBuddy.status == .ok && workBuddy.windows.first?.remainingAmountText == "825", "WorkBuddy 网络响应解析到积分")
            StubURLProtocol.responseStatus = 403
            let workBuddyDenied = await workBuddyAdapter.fetchSnapshot()
            check(workBuddyDenied.status == .error, "WorkBuddy 403不误报登录失效")
            check(workBuddyDenied.preservingAvailableData(from: workBuddy).fetchedAt == workBuddy.fetchedAt, "WorkBuddy 失败保留原始数据时间")
            StubURLProtocol.responseStatus = 401
            let workBuddyUnauthorized = await workBuddyAdapter.fetchSnapshot()
            check(workBuddyUnauthorized.status == .authRequired && workBuddyUnauthorized.note?.contains("网页请求未通过验证") == true,
                  "WorkBuddy 网页401提示会话验证，不断言用户已退出登录")
            StubURLProtocol.responseStatus = 429
            let workBuddyLimited = await workBuddyAdapter.fetchSnapshot()
            check(workBuddyLimited.status == .stale, "WorkBuddy 429标记限流")
            StubURLProtocol.responseStatus = 200
            let workBuddyCooling = await workBuddyAdapter.fetchSnapshot()
            check(workBuddyCooling.status == .stale, "WorkBuddy 冷却期间手动刷新不重复请求")

            let codexAdapter = CodexAdapter(authURL: authFile, session: session)

            StubURLProtocol.responseStatus = 200
            StubURLProtocol.responseBody = Data("""
                {"rate_limit":{"primary_window":{"limit_window_seconds":604800,"used_percent":61,"reset_at":1759876200},"secondary_window":{"limit_window_seconds":18000,"used_percent":32,"reset_at":1759271400}}}
                """.utf8)
            let codex = await codexAdapter.fetchSnapshot()
            check(codex.status == .ok, "Codex 假响应解析成功")
            check(codex.usedPercent(for: "5小时") == 32, "Codex 按窗口时长识别 5 小时额度")
            check(codex.usedPercent(for: "周") == 61, "Codex 按窗口时长识别周额度")

            StubURLProtocol.responseStatus = 429
            StubURLProtocol.responseBody = Data()
            let limitedResponse = await codexAdapter.fetchSnapshot()
            let limited = limitedResponse.preservingAvailableData(from: codex)
            check(limited.status == .stale, "429 标为过期")
            check(limited.usedPercent(for: "5小时") == 32, "限流后保留上次额度")
            check(limited.fetchedAt == codex.fetchedAt, "限流后保留原始获取时间")
            let firstRetry = RefreshBackoff.next(current: 0, snapshot: limitedResponse)
            check(firstRetry == 60, "429 后额外等待 1 分钟")
            check(RefreshBackoff.next(current: firstRetry, snapshot: limitedResponse) == 120,
                  "持续限流时额外等待逐步增加")
            check(RefreshBackoff.next(current: 900, snapshot: limitedResponse) == 900,
                  "额外等待最多 15 分钟")
            check(RefreshBackoff.next(current: 120, snapshot: codex) == 0,
                  "取得新额度后清除退避")

            StubURLProtocol.responseStatus = 401
            let unauthorized = await codexAdapter.fetchSnapshot()
                .preservingAvailableData(from: limited)
            check(unauthorized.status == .authRequired, "401 明确提示重新登录")
            check(unauthorized.usedPercent(for: "周") == 61, "登录失效后仍可看到旧额度")
            StubURLProtocol.responseStatus = 403
            let codexDenied = await codexAdapter.fetchSnapshot()
            check(codexDenied.status == .error, "Codex 403不误报登录失效")

            let wrongProvider = ProviderQuotaSnapshot(
                provider: .claude, windows: [], fetchedAt: Date(),
                status: .unavailable, source: "local-file"
            )
            check(wrongProvider.preservingAvailableData(from: codex).windows.isEmpty,
                  "不同平台的数据不会串用")
        } catch {
            failures.append("离线检查准备失败：\(error.localizedDescription)")
        }

        if failures.isEmpty {
            print("通过：全部离线检查完成，未读取真实账号数据，也未联网。")
        } else {
            fputs("失败：\(failures.joined(separator: "、"))\n", stderr)
            exit(1)
        }
    }
}
