import CryptoKit
import FleetAdapters
import FleetCore
import Foundation

private final class GeminiTaskStub: URLProtocol {
    static var list = Data(), turn = Data()
    static var listStatus = 200
    static var paths: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let path = request.url!.lastPathComponent
        Self.paths.append(path)
        let status = path == "ListConversations" ? Self.listStatus : 200
        let body = path == "token" ? Data("{\"access_token\":\"OFFLINE_TASK_TOKEN\",\"expires_in\":3600}".utf8)
            : path == "ListConversations" ? Self.list : Self.turn
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                       headerFields: ["Retry-After": "1800"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

enum GeminiTaskChecks {
    private static func varint(_ input: UInt64) -> Data {
        var value = input, data = Data()
        repeat { var byte = UInt8(value & 127); value >>= 7; if value > 0 { byte |= 128 }; data.append(byte) } while value > 0
        return data
    }
    private static func integer(_ field: Int, _ value: UInt64) -> Data { varint(UInt64(field * 8)) + varint(value) }
    private static func bytes(_ field: Int, _ value: Data) -> Data { varint(UInt64(field * 8 + 2)) + varint(UInt64(value.count)) + value }
    private static func text(_ field: Int, _ value: String) -> Data { bytes(field, Data(value.utf8)) }
    private static func conversation(_ id: String, title: String = "整理资料", state: UInt64? = nil,
                                     date: UInt64, agent: Bool = true, hidden: Bool = false) -> Data {
        var payload = text(1, id) + text(2, title) + bytes(6, integer(1, date))
            + integer(15, agent ? 1 : 0) + integer(4, hidden ? 1 : 0)
        if let state { payload += integer(19, state) }
        return bytes(1, payload)
    }
    private static func turn(_ flags: Data, date: UInt64, scheduled: Bool = false) -> Data {
        var payload = bytes(4, flags) + bytes(5, integer(1, date))
        if scheduled { payload += bytes(14, Data()) }
        return bytes(1, payload)
    }

    static func run(check: (Bool, String) -> Void) async {
        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970)), seconds = UInt64(now.timeIntervalSince1970)
        do {
            let data = conversation("c_example", state: 2, date: seconds)
                + conversation("legacy", state: 4, date: seconds, agent: false)
                + conversation("hidden", state: 4, date: seconds, hidden: true)
            let list = try GeminiTaskReader.parseList(data, accountScope: "offline", now: now)
            check(list.count == 1 && list[0].state == .running && list[0].id == "gemini:offline:c_example",
                  "Gemini任务只读桌面Agent会话，排除普通聊天和隐藏记录")
            let unknown = try GeminiTaskReader.parseList(conversation("unknown", date: seconds), accountScope: "offline", now: now)
            check(unknown[0].state == .unknown && !unknown[0].isCurrent(), "Gemini任务不凭标题或最近活动猜运行状态")
            check(try GeminiTaskReader.parseList(conversation("old", state: 2, date: seconds - 121), accountScope: "offline", now: now)[0].state == .unknown,
                  "Gemini进行中缺少新活动降为待核实")
            let expected: [UInt64: AgentTaskState] = [3: .waitingInput, 4: .completed, 5: .failed, 6: .interrupted]
            check(try expected.allSatisfy { state, expected in
                try GeminiTaskReader.parseList(conversation("state", state: state, date: seconds), accountScope: "offline", now: now)[0].state == expected
            }, "Gemini任务使用明确的等待、完成、失败、取消状态")
            check(try GeminiTaskReader.latestState(turn(integer(10, 1), date: seconds), now: now).state == .completed,
                  "Gemini最新轮次结束标记可确认完成")
            check(try GeminiTaskReader.latestState(turn(integer(10, 0), date: seconds), now: now).state == .running
                && GeminiTaskReader.latestState(turn(integer(10, 0), date: seconds - 121), now: now).state == .unknown,
                  "Gemini未结束轮次仅在活动有效期内标进行中")
            check(try GeminiTaskReader.latestState(turn(integer(11, 1), date: seconds), now: now).state == .interrupted
                && GeminiTaskReader.latestState(turn(integer(16, 1), date: seconds), now: now).state == .failed
                && GeminiTaskReader.latestState(turn(integer(21, 1), date: seconds), now: now).state == .waitingApproval,
                  "Gemini轮次区分中断、失败和待确认")
            check(try GeminiTaskReader.latestState(turn(Data(), date: seconds), now: now).state == .unknown
                && GeminiTaskReader.latestState(turn(integer(10, 1), date: seconds, scheduled: true), now: now).state == .unknown,
                  "Gemini缺状态与自动轮次不冒充当前任务")
            check(try GeminiTaskReader.latestState(bytes(4, bytes(1, Data())), now: now).state == .completed
                && GeminiTaskReader.latestState(bytes(4, bytes(2, integer(1, 7))), now: now).state == .running,
                  "Gemini支持服务器明确的最新轮次完成和Agent执行状态")
            func rejected(_ operation: () throws -> Void) -> Bool {
                do { try operation(); return false } catch { return true }
            }
            check(rejected { _ = try GeminiTaskReader.parseList(conversation("bad/id", date: seconds), accountScope: "offline", now: now) }
                && rejected { _ = try GeminiTaskReader.parseList(conversation("future", date: seconds + 3600), accountScope: "offline", now: now) }
                && rejected { _ = try GeminiTaskReader.parseList(Data([10, 128]), accountScope: "offline", now: now) },
                  "Gemini任务拒绝非法ID、未来时间和截断响应")
            check(rejected { _ = try GeminiTaskReader.parseList(data + conversation("c_example", date: seconds), accountScope: "offline", now: now) },
                  "Gemini重复会话不覆盖或伪造任务")
            let sanitized = try GeminiTaskReader.parseList(conversation("safe", title: "任务 sk-PRIVATE Bearer PRIVATE " + String(repeating: "字", count: 200), date: seconds), accountScope: "offline", now: now)[0]
            check(sanitized.title.count <= 100 && !sanitized.title.contains("PRIVATE") && sanitized.activity == nil,
                  "Gemini仅保存有限标题，隐藏凭据且不保留对话正文")
            var selected = TaskListSelection()
            selected.update(list, now: now)
            selected.restrict(source: GeminiTaskReader.source, idPrefix: "gemini:other:")
            check(selected.records.isEmpty, "Gemini切换账号清除旧账号当前任务")

            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-gemini-task-check-\(UUID())")
            defer { try? FileManager.default.removeItem(at: directory) }
            try FileManager.default.createDirectory(at: directory.appendingPathComponent("Data/user1"), withIntermediateDirectories: true)
            let key = Data(repeating: 7, count: 32)
            let keys = integer(1, 3_735_928_558) + bytes(2, integer(1, 1) + integer(2, 1) + bytes(4, key))
            let config = text(4, "user1") + bytes(6, text(1, "user1"))
            let configURL = directory.appendingPathComponent("account_config"), authURL = directory.appendingPathComponent("Data/user1/auth")
            try config.write(to: configURL)
            func install(_ account: String) throws -> Data {
                let claims = try JSONSerialization.data(withJSONObject: ["sub": account, "aud": "offline-client.apps.googleusercontent.com"])
                let jwt = "offline." + claims.base64EncodedString().replacingOccurrences(of: "=", with: "") + ".offline"
                let plain = text(1, account) + text(3, "https://www.googleapis.com/auth/assistant") + text(4, "OFFLINE_REFRESH") + text(8, jwt)
                let nonce = Data(repeating: 5, count: 12)
                let sealed = try AES.GCM.seal(plain, using: SymmetricKey(data: key), nonce: AES.GCM.Nonce(data: nonce))
                let payload = sealed.ciphertext + sealed.tag
                let header = integer(1, 1) + integer(2, 1) + integer(3, 1) + bytes(4, nonce) + integer(5, UInt64(payload.count))
                var length = UInt32(header.count).littleEndian
                let file = Data([0x2e, 0xba, 0xfe, 0xca, 0x2e, 0xba, 0xfe, 0xca])
                    + withUnsafeBytes(of: &length) { Data($0) } + header + payload
                try file.write(to: authURL); return file
            }
            let original = try install("111111111")
            let configSession = URLSessionConfiguration.ephemeral; configSession.protocolClasses = [GeminiTaskStub.self]
            let session = URLSession(configuration: configSession); defer { session.invalidateAndCancel() }
            GeminiTaskStub.list = conversation("c_example", date: seconds)
            GeminiTaskStub.turn = turn(integer(10, 1), date: seconds)
            GeminiTaskStub.paths = []; GeminiTaskStub.listStatus = 200
            let reader = GeminiTaskReader(directoryURL: directory, session: session, queryEnabled: true,
                keyReader: { keys }, clientSecretReader: { _ in "OFFLINE_CLIENT_SECRET" })
            let first = try await reader.read(now: now)
            check(first.first?.state == .completed && Set(GeminiTaskStub.paths) == ["token", "ListConversations", "ListConversationTurns"],
                  "Gemini任务查询仅用令牌和两个只读接口")
            _ = try await reader.read(now: now.addingTimeInterval(5))
            check(GeminiTaskStub.paths.count == 3, "Gemini本机检查复用30秒查询缓存")
            GeminiTaskStub.list = conversation("c_example", title: "更新后的任务名称", date: seconds)
            let renamed = try await reader.read(now: now.addingTimeInterval(31))
            check(renamed.first?.title == "更新后的任务名称" && GeminiTaskStub.paths.filter { $0 == "token" }.count == 1
                && GeminiTaskStub.paths.filter { $0 == "ListConversationTurns" }.count == 1,
                  "Gemini复用内存令牌及未变化的已结束轮次")
            check(try Data(contentsOf: configURL) == config && Data(contentsOf: authURL) == original,
                  "Gemini任务读取不改写账号和登录文件")
            _ = try install("222222222")
            let matchesBeforeRefresh = await reader.matchesCurrentAccount()
            let second = try await reader.read(now: now.addingTimeInterval(32))
            let matchesAfterRefresh = await reader.matchesCurrentAccount()
            check(!matchesBeforeRefresh && matchesAfterRefresh && first.first?.id != second.first?.id
                && GeminiTaskStub.paths.filter { $0 == "token" }.count == 2,
                  "Gemini切换账号不串用旧任务或令牌")
            let checked = await reader.checkedAt
            GeminiTaskStub.listStatus = 403
            do { _ = try await reader.read(now: now.addingTimeInterval(63)); check(false, "Gemini任务403应失败") } catch { }
            let rejectedIssue = await reader.issue
            check(await reader.checkedAt == checked && rejectedIssue?.contains("403") == true,
                  "Gemini任务403不误报退出登录，保留成功查询时间")
            GeminiTaskStub.listStatus = 429
            do { _ = try await reader.read(now: now.addingTimeInterval(94)) } catch { }
            let count = GeminiTaskStub.paths.count
            do { _ = try await reader.read(now: now.addingTimeInterval(100)) } catch { }
            let limitedIssue = await reader.issue
            check(GeminiTaskStub.paths.count == count && limitedIssue?.contains("限流") == true,
                  "Gemini任务遵守Retry-After且冷却期间不重发")
            try FileManager.default.removeItem(at: authURL)
            do { _ = try await reader.read(now: now.addingTimeInterval(101)) } catch { }
            check(await reader.accountScope == nil, "Gemini来源退出后不展示旧账号任务")
            let disconnected = GeminiTaskReader(directoryURL: directory, session: session, queryEnabled: false,
                keyReader: { fatalError("Disconnected task reader must not access keychain") })
            do { _ = try await disconnected.read() } catch { }
            check(await disconnected.accountScope == nil && GeminiTaskStub.paths.count == count,
                  "Gemini未连接时任务读取不访问凭据或网络")
        } catch { check(false, "Gemini任务离线样本准备与检查") }
    }
}
