import Foundation

/// Native Claude App cache only. Never reads CLI credentials or refreshes tokens.
enum ClaudeDesktopOAuthSession {
    struct Credential {
        let token: String
        let organization: UUID
    }
    static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/config.json")
    }
    static var isConfigured: Bool { FileManager.default.fileExists(atPath: configURL.path) }

    static func read(now: Date = Date()) throws -> Credential {
        guard let password = ClaudeDesktopSession.password(prompt: false) else { throw ClaudeDesktopSession.Failure.keychain }
        guard let data = try? Data(contentsOf: configURL), data.count < 4_000_000,
              let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClaudeDesktopSession.Failure.database
        }
        guard let account = config["lastKnownAccountUuid"] as? String,
              let encrypted = config["oauth:tokenCacheV2"] as? String,
              let blob = Data(base64Encoded: encrypted),
              let plain = ChromiumCookieCipher.decrypt(blob, host: "", version: 0, password: password),
              let cache = try? JSONSerialization.jsonObject(with: Data(plain.utf8)) as? [String: Any],
              let credential = select(cache: cache, account: account, now: now) else {
            throw ClaudeDesktopSession.Failure.signedOut
        }
        return credential
    }

    static func select(cache: [String: Any], account: String, now: Date) -> Credential? {
        guard UUID(uuidString: account) != nil else { return nil }
        var candidates: [(Credential, Int, Double)] = []
        for (key, value) in cache {
            let prefix = "acct:" + account.lowercased() + "|"
            guard key.lowercased().hasPrefix(prefix) else { continue }
            let descriptor = String(key.dropFirst(prefix.count))
            let parts = descriptor.components(separatedBy: ":https://api.anthropic.com:")
            guard parts.count == 2 else { continue }
            let identity = parts[0].split(separator: ":")
            let scopes = parts[1].split(separator: " ").map(String.init)
            guard identity.count == 2, UUID(uuidString: String(identity[0])) != nil,
                  let organization = UUID(uuidString: String(identity[1])), scopes.contains("user:profile"),
                  let entry = value as? [String: Any], entry["identityChecked"] as? Bool == true,
                  let expires = entry["expiresAt"] as? Double, expires.isFinite,
                  expires > now.timeIntervalSince1970 * 1000,
                  let token = entry["token"] as? String, !token.isEmpty,
                  !token.contains("\n"), !token.contains("\r") else { continue }
            candidates.append((Credential(token: token, organization: organization), scopes.count, expires))
        }
        // Prefer the App's profile-only credential; broader Code scopes are unnecessary.
        guard Set(candidates.map { $0.0.organization }).count == 1 else { return nil }
        return candidates.sorted { $0.1 == $1.1 ? $0.2 > $1.2 : $0.1 < $1.1 }.first?.0
    }
}
