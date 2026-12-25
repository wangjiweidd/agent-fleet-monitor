import CryptoKit
import FleetAdapters
import FleetCore
import Foundation

private final class GeminiStub: URLProtocol {
    static var quota = Data()
    static var quotaStatus = 200
    static var tokenStatus = 200
    static var tokenError = ""
    static var tokenCount = 0
    static var quotaCount = 0
    static var bearerHeaders: [String] = []
    static var tokenFormsValid: [Bool] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let isToken = request.url!.path.contains("oauth2")
        let status: Int, body: Data
        if isToken {
            var requestBody = request.httpBody
            if requestBody == nil, let stream = request.httpBodyStream {
                stream.open()
                var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count <= 0 { break }
                    data.append(contentsOf: buffer.prefix(count))
                }
                stream.close(); requestBody = data
            }
            var form = URLComponents()
            form.percentEncodedQuery = requestBody.flatMap { String(data: $0, encoding: .utf8) }
            let items = form.queryItems ?? []
            Self.tokenFormsValid.append(items.first { $0.name == "scope" }?.value == "https://www.googleapis.com/auth/assistant"
                && items.first { $0.name == "client_secret" }?.value == "OFFLINE_CLIENT_SECRET")
            Self.tokenCount += 1
            status = Self.tokenStatus
            body = status == 200 ? Data("{\"access_token\":\"OFFLINE_TOKEN_\(Self.tokenCount)\",\"expires_in\":3600}".utf8)
                : Data("{\"error\":\"\(Self.tokenError)\"}".utf8)
        } else {
            Self.quotaCount += 1
            Self.bearerHeaders.append(request.value(forHTTPHeaderField: "Authorization") ?? "")
            status = Self.quotaStatus; body = Self.quota
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                       headerFields: ["Retry-After": "1800"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

enum GeminiChecks {
    private static func varint(_ input: UInt64) -> Data {
        var result = Data(), value = input
        repeat {
            var byte = UInt8(value & 127); value >>= 7
            if value > 0 { byte |= 128 }
            result.append(byte)
        } while value > 0
        return result
    }
    private static func integer(_ field: Int, _ value: UInt64) -> Data {
        varint(UInt64(field * 8)) + varint(value)
    }
    private static func bytes(_ field: Int, _ value: Data) -> Data {
        varint(UInt64(field * 8 + 2)) + varint(UInt64(value.count)) + value
    }
    private static func text(_ field: Int, _ value: String) -> Data { bytes(field, Data(value.utf8)) }
    private static func pool(_ type: UInt64, percent: Float?, reset: UInt64? = nil,
                             remaining: UInt64? = nil, cap: UInt64? = nil) -> Data {
        var gxu = Data()
        if let percent {
            var bits = percent.bitPattern.littleEndian
            gxu += Data([21]) + withUnsafeBytes(of: &bits) { Data($0) }
        }
        if let reset { gxu += bytes(1, integer(1, reset)) }
        if let remaining { gxu += integer(5, remaining) }
        if let cap { gxu += integer(6, cap) }
        return bytes(3, integer(1, type) + bytes(2, gxu))
    }

    static func run(check: (Bool, String) -> Void) async {
        let valid = pool(2, percent: 0.62, reset: 1_800_000_000) + pool(1, percent: 0.24, reset: 1_790_000_000)
        let windows = GeminiAdapter.parseResponse(valid)
        check(windows?.map(\.name) == ["5小时", "周"] && abs((windows?.first?.usedPercent ?? -1) - 24) < 0.0001,
              "Gemini 按预算池识别双周期，不依赖返回顺序")
        check(abs((GeminiAdapter.parseResponse(pool(1, percent: 0.08))?.first?.usedPercent ?? -1) - 8) < 0.0001
              && GeminiAdapter.parseResponse(pool(1, percent: 1))?.first?.usedPercent == 100,
              "Gemini 服务器0到1比例转换为百分比")
        check(windows?.last?.resetsAt == Date(timeIntervalSince1970: 1_800_000_000), "Gemini 使用服务器重置时间")
        check(GeminiAdapter.parseResponse(pool(1, percent: 0))?.first?.usedPercent == 0, "Gemini 保留服务器明确给出的零用量")
        check(GeminiAdapter.parseResponse(pool(1, percent: nil, remaining: 75, cap: 100))?.first?.usedPercent == 25,
              "Gemini 仅在已知剩余和上限时计算比例")
        check(GeminiAdapter.parseResponse(pool(1, percent: nil)) == nil, "Gemini 缺用量不伪造零消耗")
        check(GeminiAdapter.parseResponse(pool(1, percent: .nan)) == nil &&
              GeminiAdapter.parseResponse(pool(1, percent: 1.01)) == nil &&
              GeminiAdapter.parseResponse(pool(1, percent: -0.01)) == nil, "Gemini 拒绝非有限与越界比例")
        check(GeminiAdapter.parseResponse(valid + pool(1, percent: 0)) == nil, "Gemini 拒绝重复周期")
        check(GeminiAdapter.parseResponse(Data([26, 128])) == nil && GeminiAdapter.parseResponse(Data()) == nil,
              "Gemini 截断或空响应不伪造额度")
        check(GeminiAdapter.retryDelay("1800") == 1800 && GeminiAdapter.retryDelay("-1") == 60,
              "Gemini 遵守 Retry-After 并拒绝负冷却时间")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-gemini-check-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            try FileManager.default.createDirectory(at: directory.appendingPathComponent("Data/user1"), withIntermediateDirectories: true)
            let key = Data(repeating: 7, count: 32)
            let keys = integer(1, 3_735_928_558) + bytes(2, integer(1, 1) + integer(2, 1) + bytes(4, key))
            let config = text(4, "user1") + bytes(6, text(1, "user1") + integer(2, 2))
            let configURL = directory.appendingPathComponent("account_config")
            let authURL = directory.appendingPathComponent("Data/user1/auth")
            try config.write(to: configURL)
            func installCredential(_ account: String, jwtAccount: String? = nil) throws -> Data {
                let claims = try JSONSerialization.data(withJSONObject: ["sub": jwtAccount ?? account,
                    "aud": "offline-client.apps.googleusercontent.com"])
                let jwt = "offline." + claims.base64EncodedString().replacingOccurrences(of: "=", with: "") + ".offline"
                let plain = text(1, account) + text(3, "https://www.googleapis.com/auth/gemini https://www.googleapis.com/auth/assistant")
                    + text(4, "OFFLINE_REFRESH") + text(8, jwt)
                let nonce = try AES.GCM.Nonce(data: Data(repeating: 5, count: 12))
                let sealed = try AES.GCM.seal(plain, using: SymmetricKey(data: key), nonce: nonce)
                let payload = sealed.ciphertext + sealed.tag
                let preamble = integer(1, 1) + integer(2, 1) + integer(3, 1)
                    + bytes(4, Data(repeating: 5, count: 12)) + integer(5, UInt64(payload.count))
                var length = UInt32(preamble.count).littleEndian
                let file = Data([0x2e, 0xba, 0xfe, 0xca, 0x2e, 0xba, 0xfe, 0xca])
                    + withUnsafeBytes(of: &length) { Data($0) } + preamble + payload
                try file.write(to: authURL)
                return file
            }
            let original = try installCredential("123456789")
            GeminiStub.quota = valid; GeminiStub.quotaStatus = 200; GeminiStub.tokenStatus = 200
            GeminiStub.tokenCount = 0; GeminiStub.quotaCount = 0; GeminiStub.bearerHeaders = []; GeminiStub.tokenFormsValid = []
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [GeminiStub.self]
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            let adapter = GeminiAdapter(directoryURL: directory, session: session, queryEnabled: true, keyReader: { keys },
                                        clientSecretReader: { _ in "OFFLINE_CLIENT_SECRET" })
            let first = await adapter.fetchSnapshot()
            check(first.status == .ok && abs((first.remainingPercent(for: "周") ?? -1) - 38) < 0.0001,
                  "Gemini 加密桌面会话可取得真实响应结构")
            check(GeminiStub.tokenFormsValid == [true], "Gemini 令牌只请求已授予的额度权限并携带App客户端配置")
            _ = await adapter.fetchSnapshot()
            check(GeminiStub.tokenCount == 1 && GeminiStub.quotaCount == 2, "Gemini 内存令牌复用，轮询不重复兑换")
            check(try Data(contentsOf: authURL) == original && Data(contentsOf: configURL) == config,
                  "Gemini 查询不改写登录和当前账号文件")
            _ = try installCredential("987654321")
            _ = await adapter.fetchSnapshot()
            check(GeminiStub.tokenCount == 2 && GeminiStub.bearerHeaders.last == "Bearer OFFLINE_TOKEN_2",
                  "Gemini 账号切换后不串用旧令牌")
            GeminiStub.quotaStatus = 403
            let denied = await adapter.fetchSnapshot()
            check(denied.status == .error && denied.preservingAvailableData(from: first).fetchedAt == first.fetchedAt,
                  "Gemini 403不误报退出登录，保留原始额度时间")
            GeminiStub.quotaStatus = 429
            check(await adapter.fetchSnapshot().status == .stale, "Gemini 429进入冷却")
            let requests = GeminiStub.quotaCount
            _ = await adapter.fetchSnapshot()
            check(GeminiStub.quotaCount == requests, "Gemini 冷却期间手动刷新不重复请求")
            GeminiStub.quotaStatus = 200; GeminiStub.tokenStatus = 400; GeminiStub.tokenError = "invalid_grant"
            let revoked = await GeminiAdapter(directoryURL: directory, session: session, queryEnabled: true, keyReader: { keys },
                clientSecretReader: { _ in "OFFLINE_CLIENT_SECRET" }).fetchSnapshot()
            check(revoked.status == .authRequired, "Gemini invalid_grant明确提示原 App 登录失效")
            _ = try installCredential("123456789", jwtAccount: "987654321")
            let mismatched = await GeminiAdapter(directoryURL: directory, session: session, queryEnabled: true, keyReader: { keys },
                clientSecretReader: { _ in "OFFLINE_CLIENT_SECRET" }).fetchSnapshot()
            check(mismatched.status == .unavailable, "Gemini 身份不一致拒绝猜测账号")
            var corrupt = original; corrupt[corrupt.count - 1] ^= 1; try corrupt.write(to: authURL)
            let malformed = await GeminiAdapter(directoryURL: directory, session: session, queryEnabled: true, keyReader: { keys },
                clientSecretReader: { _ in "OFFLINE_CLIENT_SECRET" }).fetchSnapshot()
            check(malformed.status == .unavailable, "Gemini 密文校验失败不误报登录")
            let disabled = await GeminiAdapter(directoryURL: directory, session: session, queryEnabled: false,
                keyReader: { fatalError("Disconnected Gemini must not access Keychain") }).fetchSnapshot()
            check(disabled.status == .authRequired && disabled.windows.isEmpty, "Gemini 未连接时不访问钥匙串或兑换令牌")
        } catch { check(false, "Gemini 离线样本准备与检查") }
    }
}
