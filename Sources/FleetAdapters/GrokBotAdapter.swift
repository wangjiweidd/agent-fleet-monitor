import Foundation
import Security
import LocalAuthentication
import CommonCrypto
import FleetCore

/// Reads Grok Bot's active account in memory; never writes its credential store.
public struct GrokBotAdapter: QuotaAdapter {
    public let provider: Provider = .grokBot
    public let sourceDescription = "grok-bot-usage"
    private let secretsURL: URL
    private let session: URLSession

    public init(secretsURL: URL? = nil, session: URLSession = .shared) {
        self.secretsURL = secretsURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Grok Bot/sand-secrets.json")
        self.session = session
    }

    public func fetchSnapshot() async -> ProviderQuotaSnapshot {
        func failure(_ status: SnapshotStatus, _ note: String) -> ProviderQuotaSnapshot {
            ProviderQuotaSnapshot(provider: .grokBot, windows: [], fetchedAt: Date(),
                                  status: status, source: sourceDescription, note: note)
        }
        guard let data = try? Data(contentsOf: secretsURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let encrypted = Self.activeEncryptedToken(root) else {
            return failure(.authRequired, "请先在 Grok Bot 登录")
        }
        guard let password = Self.safeStoragePassword(prompt: false) else {
            return failure(.authRequired, "请在设置中连接 Grok Bot；钥匙串锁定时需先解锁")
        }
        guard let token = Self.decrypt(encrypted, password: password), !token.isEmpty else {
            return failure(.unavailable, "Grok Bot 登录格式变化或凭据不可读")
        }
        var request = URLRequest(url: URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetSandUsageStatus")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.httpBody = Data("{}".utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 { return failure(.authRequired, "Grok Bot 登录已失效，请检查原 App 登录") }
            // 403 is a request rejection, not evidence of a signed-out account.
            if status == 403 { return failure(.error, "Grok Bot 用量请求被拒绝（HTTP 403），稍后自动重试") }
            if status == 429 { return failure(.stale, "Grok Bot 请求过于频繁，稍后自动重试") }
            guard status == 200, let values = Self.parse(data) else {
                return failure(.unavailable, "Grok Bot 用量暂不可读（\(status)）")
            }
            return ProviderQuotaSnapshot(provider: .grokBot,
                windows: [QuotaWindow(name: "周额度", usedPercent: values.usedPercent, resetsAt: values.resetsAt)],
                fetchedAt: Date(), status: .ok, source: sourceDescription,
                note: "来自 Grok Bot 周额度；不切换窗口")
        } catch {
            return failure(.error, "Grok Bot 用量请求失败")
        }
    }

    public struct Values {
        public let usedPercent: Double
        public let resetsAt: Date?
    }

    public static func parse(_ data: Data) -> Values? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["usesPooledEnterpriseAllowance"] as? Bool != true,
              let used = (root["usagePercent"] ?? root["usage_percent"]) as? NSNumber,
              used.doubleValue.isFinite, used.doubleValue >= 0 else { return nil }
        let reset = root["nextResetTimestampUtc"] ?? root["next_reset_timestamp_utc"]
        var date: Date?
        if let value = reset as? String {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            date = formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        } else if let object = reset as? [String: Any],
                  let seconds = Double(String(describing: object["seconds"] ?? "")) {
            date = Date(timeIntervalSince1970: seconds)
        }
        return Values(usedPercent: used.doubleValue, resetsAt: date)
    }

    /// Only the user-triggered connection action may show a Keychain prompt.
    public static func authorizeAccess() async -> Bool {
        await Task.detached { safeStoragePassword(prompt: true) != nil }.value
    }

    private static func activeEncryptedToken(_ root: [String: Any]) -> String? {
        if let record = root["cursor-accounts"] as? String,
           let data = record.data(using: .utf8),
           let accounts = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let active = accounts["active"] as? String,
           let all = accounts["accounts"] as? [String: [String: String]],
           let token = all[active]?["cursor-access-token"] { return token }
        return root["cursor-access-token"] as? String
    }

    private static func safeStoragePassword(prompt: Bool) -> Data? {
        let context = LAContext()
        context.interactionNotAllowed = !prompt
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Grok Bot Safe Storage",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context,
        ]
        // Legacy keychain ACLs require this flag as well as LAContext to suppress dialogs.
        if !prompt { query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail }
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    /// Chromium OSCrypt macOS v10: PBKDF2-SHA1, AES-128-CBC, PKCS7.
    private static func decrypt(_ value: String, password: Data) -> String? {
        let encoded = value.hasPrefix("scoped:v1:") ? String(value.split(separator: ":", maxSplits: 3).last ?? "") : value
        guard let encrypted = Data(base64Encoded: encoded), encrypted.starts(with: Data("v10".utf8)),
              encrypted.count > 3 else { return nil }
        let salt = Data("saltysalt".utf8)
        var key = Data(count: 16)
        let derived = key.withUnsafeMutableBytes { keyBytes in
            password.withUnsafeBytes { passwordBytes in
                salt.withUnsafeBytes { saltBytes in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBytes.baseAddress?.assumingMemoryBound(to: Int8.self), password.count,
                        saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                        keyBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), 16)
                }
            }
        }
        guard derived == kCCSuccess else { return nil }
        let ciphertext = Data(encrypted.dropFirst(3))
        let iv = Data(repeating: 0x20, count: 16)
        var plaintext = Data(count: ciphertext.count + 16)
        var count = 0
        let capacity = plaintext.count
        let status = plaintext.withUnsafeMutableBytes { output in
            key.withUnsafeBytes { keyBytes in
                iv.withUnsafeBytes { ivBytes in
                    ciphertext.withUnsafeBytes { input in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress, 16, ivBytes.baseAddress, input.baseAddress, ciphertext.count,
                            output.baseAddress, capacity, &count)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return String(data: plaintext.prefix(count), encoding: .utf8)
    }
}
