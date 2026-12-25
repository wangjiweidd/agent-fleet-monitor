import FleetAdapters
import FleetCore
import Foundation

private final class AntigravityTaskStub: URLProtocol {
    static var body = Data()
    static var status = 200
    static var requests = 0
    static var valid = true
    static var afterResponse: (() -> Void)?
    static var plainHTTP = false
    static var schemes: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests += 1
        Self.schemes.append(request.url?.scheme ?? "")
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var data = Data(), buffer = [UInt8](repeating: 0, count: 512)
            while stream.hasBytesAvailable {
                let size = stream.read(&buffer, maxLength: buffer.count)
                if size <= 0 { break }; data.append(contentsOf: buffer.prefix(size))
            }
            body = data
        }
        Self.valid = Self.valid && request.url?.host == "127.0.0.1"
            && request.url?.path == "/exa.language_server_pb.LanguageServerService/GetAllCascadeTrajectories"
            && request.httpMethod == "POST" && body == Data("{}".utf8)
            && request.value(forHTTPHeaderField: "x-codeium-csrf-token") == "OFFLINE_CSRF"
            && request.value(forHTTPHeaderField: "Authorization") == nil
        if Self.plainHTTP && request.url?.scheme == "https" {
            client?.urlProtocol(self, didFailWithError: URLError(.secureConnectionFailed))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil,
                                       headerFields: ["Retry-After": "600"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        Self.afterResponse?()
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

enum AntigravityTaskChecks {
    static func run(check: (Bool, String) -> Void) async {
        let now = Date()
        func record(_ id: String, status: String = "CASCADE_RUN_STATUS_IDLE", reason: String = "EXECUTOR_TERMINATION_REASON_NO_TOOL_CALL") -> [String: Any] {
            ["trajectoryId": "execution-\(id)", "trajectoryMetadata": ["rootConversationId": id],
             "trajectoryType": "CORTEX_TRAJECTORY_TYPE_CASCADE", "status": status,
             "latestExecutorTerminationReason": reason, "annotations": ["title": "示例会话"],
             "lastModifiedTime": ISO8601DateFormatter().string(from: now)]
        }
        func payload(_ map: [String: [String: Any]]) -> Data { try! JSONSerialization.data(withJSONObject: ["trajectorySummaries": map]) }
        func parse(_ map: [String: [String: Any]]) -> [AgentTaskRecord]? {
            try? AntigravityTaskReader.parseResponse(payload(map), accountScope: "offline", now: now)
        }
        let idle = record("one"), running = record("two", status: "CASCADE_RUN_STATUS_RUNNING")
        let sample = payload(["one": idle, "two": running])
        check(parse(["one": idle])?.first?.state == .idle, "Antigravity 空闲会话不伪造成任务已完成")
        check(parse(["two": running])?.first?.state == .running, "Antigravity 采用明确的运行状态")
        check(parse(["one": record("one", status: "CASCADE_RUN_STATUS_BUSY")])?.first?.state == .running, "Antigravity BUSY状态可显示进行中")
        check(parse(["one": record("one", status: "CASCADE_RUN_STATUS_CANCELING")])?.first?.state == .unknown, "Antigravity 正在取消不假定已中断")
        check(parse(["one": record("one", reason: "EXECUTOR_TERMINATION_REASON_ERROR")])?.first?.state == .failed, "Antigravity 保留明确失败状态")
        check(parse(["one": record("one", reason: "EXECUTOR_TERMINATION_REASON_USER_CANCELED")])?.first?.state == .interrupted, "Antigravity 保留明确用户中断")
        let item = parse(["one": idle])!.first!
        var selection = TaskListSelection(); selection.update([item], now: now)
        check(selection.records[item.id] != nil && !item.state.isActive, "Antigravity 空闲会话纳入近期记录，仍不算进行中")
        selection.dismiss(item); selection.update([item], now: now)
        check(selection.records.isEmpty, "Antigravity 已清除的空闲记录不会立即重新出现")
        check(item.desktopSessionID == "one" && item.id == "antigravity:offline:one", "Antigravity 会话ID使用根会话而不是执行轨迹ID")
        var child = record("one"); child["trajectoryMetadata"] = ["rootConversationId": "parent"]
        check(parse(["one": child])?.isEmpty == true, "Antigravity 排除子代理轨迹")
        var background = idle; background["trajectoryType"] = "CORTEX_TRAJECTORY_TYPE_AUTO_CASCADE"
        check(parse(["one": background])?.isEmpty == true, "Antigravity 排除后台自动轨迹")
        var hidden = idle; hidden["annotations"] = ["title": "示例隐藏记录", "isHidden": true]
        check(parse(["one": hidden])?.isEmpty == true, "Antigravity 排除明确隐藏会话")
        var title = idle; title["annotations"] = ["title": "示例标题 sk-FAKEVALUE access_token=FAKEVALUE " + String(repeating: "长", count: 150)]
        let redacted = parse(["one": title])?.first?.title ?? ""
        check(redacted.count <= 100 && !redacted.contains("FAKEVALUE"), "Antigravity 标题有界且常见凭据格式隐藏")
        var automatic = idle; automatic["annotations"] = ["title": "automation: 示例自动任务"]
        check(parse(["one": automatic])?.isEmpty == true, "Antigravity 排除自动任务标题")
        var old = idle; old["lastModifiedTime"] = ISO8601DateFormatter().string(from: now.addingTimeInterval(-15 * 86400))
        check(parse(["one": old])?.isEmpty == true, "Antigravity 只纳入近期14天会话")
        var future = idle; future["lastModifiedTime"] = ISO8601DateFormatter().string(from: now.addingTimeInterval(1000))
        check(parse(["one": future]) == nil, "Antigravity 拒绝未来时间")
        var invalid = idle; invalid["lastModifiedTime"] = "invalid"
        check(parse(["one": invalid]) == nil && parse(["../../one": idle]) == nil, "Antigravity 拒绝非法时间和ID")
        check((try? AntigravityTaskReader.parseResponse(Data("{}".utf8), accountScope: "offline"))?.isEmpty == true,
              "Antigravity 接受Proto3省略空会话列表")
        check((try? AntigravityTaskReader.parseResponse(Data("{\"changed\":true}".utf8), accountScope: "offline")) == nil,
              "Antigravity 响应变化不伪造空列表")

        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [AntigravityTaskStub.self]
        let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
        var scope = Data("OFFLINE_ACCOUNT_A".utf8), current = true
        let reader = AntigravityTaskReader(session: session, connectionReader: {
            .init(ports: [8000], csrfToken: "OFFLINE_CSRF", isCurrent: { current })
        }, scopeReader: { scope })
        AntigravityTaskStub.body = sample
        let first = try? await reader.read(now: now)
        check(first?.count == 2 && AntigravityTaskStub.valid, "Antigravity 任务仅请求只读摘要接口")
        AntigravityTaskStub.plainHTTP = true; AntigravityTaskStub.schemes = []
        let httpReader = AntigravityTaskReader(session: session, connectionReader: {
            .init(ports: [8000], csrfToken: "OFFLINE_CSRF", isCurrent: { current })
        }, scopeReader: { scope })
        let httpTasks = try? await httpReader.read(now: now)
        check(httpTasks?.count == 2 && AntigravityTaskStub.valid && AntigravityTaskStub.schemes == ["https", "http"],
              "Antigravity 任务适配同一已核验服务的HTTP协议")
        AntigravityTaskStub.plainHTTP = false
        let count = AntigravityTaskStub.requests; _ = try? await reader.read(now: now.addingTimeInterval(1))
        check(AntigravityTaskStub.requests == count, "Antigravity 任务30秒内复用结果")
        AntigravityTaskStub.status = 403
        let denied = try? await reader.read(now: now.addingTimeInterval(31))
        let deniedIssue = await reader.issue
        let stillMatches = await reader.matchesCurrentAccount()
        check(denied == nil && deniedIssue?.contains("403") == true && stillMatches, "Antigravity 任务403保留账号绑定，不误报登录")
        scope = Data("OFFLINE_ACCOUNT_B".utf8)
        check(!(await reader.matchesCurrentAccount()), "Antigravity 任务账号切换可立即识别")
        AntigravityTaskStub.status = 200
        let second = try? await reader.read(now: now.addingTimeInterval(32))
        check(second?.first?.id != first?.first?.id, "Antigravity 任务新账号ID与旧账号隔离")
        AntigravityTaskStub.afterResponse = { current = false }
        let changed = try? await reader.read(now: now.addingTimeInterval(63))
        let changedScope = await reader.accountScope
        check(changed == nil && changedScope == nil, "Antigravity 查询中服务切换拒绝旧结果")
        current = true; AntigravityTaskStub.afterResponse = nil
        AntigravityTaskStub.status = 429
        _ = try? await reader.read(now: now.addingTimeInterval(64))
        let limited = AntigravityTaskStub.requests
        _ = try? await reader.read(now: now.addingTimeInterval(65))
        check(AntigravityTaskStub.requests == limited, "Antigravity 任务429遵守冷却，不重复请求")
    }
}
