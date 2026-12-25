import Foundation
import FleetCore
import FleetAdapters
import CommonCrypto

private final class QwenProtocol: URLProtocol {
    static var status = 200
    static var body = Data()
    static var requests: [URLRequest] = []
    static var retryAfter: String?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil,
                                       headerFields: Self.retryAfter.map { ["Retry-After": $0] })!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

enum QwenWorkChecks {
    static func run(check: (Bool, String) -> Void) async {
        func json(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let auth: [String: Any] = [
            "schemaVersion": 3, "loginMethod": "browser", "authRealm": "standard",
            "refreshStrategy": "oauth_web_identity", "token": "fixture-token", "expiresAt": "2099-01-01T00:00:00.000Z",
            "endpoints": ["protocol": "native-oauth-iam-business", "apiOrigin": "https://gateway.qwenwork.cn",
                          "webIdentityApiOrigin": "https://qwenwork.cn"],
            "user": ["id": "fixture-account", "isBiz": false], "webIdentitySession": ["phase": "active"]
        ]
        let credential = try! QwenWorkAdapter.parseCredential(json(auth), now: now)
        check(credential.userID == "fixture-account" && !credential.isBusiness, "千问办公绑定当前 CN 桌面账号")
        for (key, value) in [("schemaVersion", 2 as Any), ("loginMethod", "pat"), ("expiresAt", "2020-01-01T00:00:00Z"),
                             ("token", "fixture\r\ntoken"), ("webIdentitySession", ["phase": "reauth_required"])] {
            var invalid = auth; invalid[key] = value
            check((try? QwenWorkAdapter.parseCredential(json(invalid), now: now)) == nil, "千问办公拒绝失效或非当前登录字段 \(key)")
        }
        var invalid = auth
        invalid["endpoints"] = ["protocol": "native-oauth-iam-business", "apiOrigin": "https://openapi.qoder.com.cn",
                                "webIdentityApiOrigin": "https://qwenwork.cn"]
        check((try? QwenWorkAdapter.parseCredential(json(invalid), now: now)) == nil, "千问办公拒绝将凭据发往旧 Qoder 或其他来源")
        invalid = auth; invalid["user"] = ["id": "fixture-account", "isBiz": true]
        check((try? QwenWorkAdapter.parseCredential(json(invalid), now: now)) == nil, "千问办公企业身份不完整时拒绝猜测")

        func response(_ quota: [String: Any], account: String = "fixture-account", code: String = "ok") -> Data {
            json(["code": code, "data": ["user": ["id": account, "is_biz": false], "quota": quota]])
        }
        let balance = response(["remaining": 899.9993, "total": NSNull(), "used": NSNull()])
        let values = QwenWorkAdapter.parse(balance, credential: credential)
        check(values?.remainingText == "899.9993" && values?.usedPercent == nil, "千问办公仅返回余额时保留小数，不伪造总额或百分比")
        check(QwenWorkAdapter.parse(response(["remaining": 0]), credential: credential)?.remainingText == "0", "千问办公真实零积分可显示")
        check(QwenWorkAdapter.parse(response(["total": 100, "used": 25, "remaining": 75]), credential: credential)?.usedPercent == 25,
              "千问办公官方总额与已用均存在时计算比例")
        for quota: [String: Any] in [[:], ["remaining": true], ["remaining": -1], ["remaining": "100"],
                                    ["remaining": 100, "total": true], ["remaining": 100, "used": -1]] {
            check(QwenWorkAdapter.parse(response(quota), credential: credential) == nil, "千问办公拒绝缺失、布尔、字符串或负积分")
        }
        check(QwenWorkAdapter.parse(response(["remaining": 100], account: "other-account"), credential: credential) == nil,
              "千问办公响应账号切换时不串用余额")
        check(QwenWorkAdapter.parse(response(["remaining": 100], code: "error"), credential: credential) == nil,
              "千问办公业务错误不算成功额度")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-qwen-check-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("auth-v2.dat")
            let password = Data("fixture-password".utf8)
            let encrypted = encrypt(json(auth), password: password)
            try encrypted.write(to: file)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [QwenProtocol.self]
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            QwenProtocol.requests = []; QwenProtocol.status = 200; QwenProtocol.body = balance
            let adapter = QwenWorkAdapter(authURL: file, session: session, passwordReader: { password })
            let success = await adapter.fetchSnapshot()
            check(success.status == .ok && success.provider == .qwenWork && success.source == "qwenwork-desktop-quota",
                  "千问办公加密桌面会话可取得新成功快照")
            let request = QwenProtocol.requests.first
            check(request?.url?.host == "gateway.qwenwork.cn" && request?.url?.path == "/api/v1/adapter/user/account-context"
                  && request?.httpMethod == "GET" && request?.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-token",
                  "千问办公只请求已核对的官方只读额度接口")
            let count = QwenProtocol.requests.count
            let status = await adapter.dailyCreditStatus(), claim = await adapter.claimDailyCredit()
            check(status.state == .unavailable && claim.state == .unavailable && QwenProtocol.requests.count == count,
                  "千问办公未开放签到时不发请求或伪造领取成功")
            let old = ProviderQuotaSnapshot(provider: .qoder, windows: [.init(name: "积分", usedPercent: nil, resetsAt: nil, remainingAmountText: "300")],
                                            fetchedAt: now, status: .ok, source: "qoder-quota-api")
            check(!Provider.monitored.contains(.qoder) && Provider.monitored.contains(.qwenWork)
                  && Provider(rawValue: "qoder") == .qoder && !Provider.monitored.contains(old.provider),
                  "旧 Qoder 缓存保持可解码，退出当前监控且不迁移成千问办公")
            for http in [401, 403, 404, 500, 429] {
                QwenProtocol.status = http; QwenProtocol.retryAfter = http == 429 ? "120" : nil
                let failure = await adapter.fetchSnapshot()
                let preserved = failure.preservingAvailableData(from: success)
                check(failure.status == (http == 401 ? .authRequired : http == 429 ? .stale : .error)
                      && preserved.fetchedAt == success.fetchedAt && preserved.windows == success.windows,
                      "千问办公 HTTP \(http) 分类正确并保留原始成功数据与时间")
                check(failure.preservingAvailableData(from: old).windows.isEmpty, "旧 Qoder 余额不成为千问办公失败时的历史值")
            }
            let beforeCooldown = QwenProtocol.requests.count
            _ = await adapter.fetchSnapshot()
            check(QwenProtocol.requests.count == beforeCooldown, "千问办公 429 遵守 Retry-After，冷却期间不再请求")
            QwenProtocol.status = 200; QwenProtocol.retryAfter = nil
            let locked = await QwenWorkAdapter(authURL: file, session: session, passwordReader: { nil }).fetchSnapshot()
            check(locked.status == .authRequired && locked.note?.contains("钥匙串") == true && QwenProtocol.requests.count == beforeCooldown,
                  "千问办公钥匙串未授权与未登录分开，不自动弹窗或发请求")
            let missing = await QwenWorkAdapter(authURL: directory.appendingPathComponent("missing.dat"), session: session,
                                                 passwordReader: { password }).fetchSnapshot()
            check(missing.status == .authRequired && missing.windows.isEmpty && QwenProtocol.requests.count == beforeCooldown,
                  "千问办公未登录时不访问 Qoder 登录文件或网络")
            let retained = try Data(contentsOf: file)
            check(retained == encrypted, "千问办公源登录文件保持字节不变")
        } catch { check(false, "千问办公离线检查准备失败") }
    }

    /// Independent synthetic Electron fixture, never using a real account or keychain.
    private static func encrypt(_ data: Data, password: Data) -> Data {
        let salt = Data("saltysalt".utf8), iv = Data(repeating: 0x20, count: 16)
        var key = Data(count: 16)
        let derived = key.withUnsafeMutableBytes { keyBytes in
            password.withUnsafeBytes { passwordBytes in
                salt.withUnsafeBytes { saltBytes in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), passwordBytes.baseAddress?.assumingMemoryBound(to: Int8.self), password.count,
                                        saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
                                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                                        keyBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), 16)
                }
            }
        }
        precondition(derived == kCCSuccess)
        var output = Data(count: data.count + 16), written = 0
        let capacity = output.count
        let status = output.withUnsafeMutableBytes { out in
            key.withUnsafeBytes { key in
                iv.withUnsafeBytes { iv in
                    data.withUnsafeBytes { input in
                        CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                key.baseAddress, 16, iv.baseAddress, input.baseAddress, data.count, out.baseAddress, capacity, &written)
                    }
                }
            }
        }
        precondition(status == kCCSuccess)
        return Data("v10".utf8) + output.prefix(written)
    }
}
