import Foundation
import Security
import LocalAuthentication
import SQLite3

/// Only exact Muse domains are read. Keys and cookies stay in memory.
enum MuseChromeSession {
    enum Failure: Error { case keychain, noSession, database }
    static func password(prompt: Bool, reason: String = "允许 Agent Fleet Monitor 在后台读取 Muse 额度") -> Data? {
        let context = LAContext()
        context.interactionNotAllowed = !prompt
        context.localizedReason = reason
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Chrome Safe Storage",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context,
        ]
        // Legacy Chrome ACLs require this flag as well as LAContext to suppress dialogs.
        if !prompt { query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail }
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess else { return nil }
        return value as? Data
    }

    static func cookieHeader() throws -> String {
        guard let password = password(prompt: false) else { throw Failure.keychain }
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Google/Chrome/Default/Cookies").path
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db); throw Failure.database
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 1000)
        var meta: OpaquePointer?
        var version = 0
        if sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key='version'", -1, &meta, nil) == SQLITE_OK,
           sqlite3_step(meta) == SQLITE_ROW, let value = sqlite3_column_text(meta, 0) {
            version = Int(String(cString: value)) ?? 0
        }
        sqlite3_finalize(meta)
        guard version > 0 else { throw Failure.database }
        var stmt: OpaquePointer?
        let sql = "SELECT host_key,name,encrypted_value,path FROM cookies WHERE host_key IN ('.muse.ai','muse.ai') AND (expires_utc = 0 OR expires_utc > (strftime('%s','now')+11644473600)*1000000) ORDER BY length(path) DESC"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw Failure.database }
        defer { sqlite3_finalize(stmt) }
        var cookies: [String: String] = [:]
        var order: [String] = []
        var step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            let host = String(cString: sqlite3_column_text(stmt, 0))
            let name = String(cString: sqlite3_column_text(stmt, 1))
            let path = String(cString: sqlite3_column_text(stmt, 3))
            let count = Int(sqlite3_column_bytes(stmt, 2))
            if path == "/", cookies[name] == nil, count > 3,
               let bytes = sqlite3_column_blob(stmt, 2),
               let value = ChromiumCookieCipher.decrypt(Data(bytes: bytes, count: count), host: host, version: version, password: password) {
                cookies[name] = value; order.append(name)
            }
            step = sqlite3_step(stmt)
        }
        guard step == SQLITE_DONE else { throw Failure.database }
        guard cookies["hatch_sess"] != nil else { throw Failure.noSession }
        return order.compactMap { name in cookies[name].map { name + "=" + $0 } }.joined(separator: "; ")
    }

}
