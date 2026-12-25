import Foundation
import SQLite3

/// WorkBuddy website only. No client auth file is accessed or refreshed.
enum WorkBuddyChromeSession {
    enum Failure: Error { case keychain, noSession, database }
    /// An update can replace Info.plist while the old Chrome process keeps running.
    /// Last Version records the browser actually used by this user data directory (even after exit).
    static var userAgent: String {
        let versionURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Google/Chrome/Last Version")
        let lastVersion = (try? String(contentsOf: versionURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let infoURL = URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/Info.plist")
        let data = try? Data(contentsOf: infoURL)
        let info = data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
        let major = lastVersion?.split(separator: ".").first.flatMap { Int($0) }
            ?? (info?["CFBundleShortVersionString"] as? String)?.split(separator: ".").first.flatMap { Int($0) }
        // No fixed release number: omit the version if Chrome metadata is unavailable.
        let chrome = major.map { " Chrome/\($0).0.0.0" } ?? ""
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko)" + chrome + " Safari/537.36"
    }
    static func authorize() -> Bool {
        MuseChromeSession.password(prompt: true, reason: "允许 Agent Fleet 在后台读取 WorkBuddy 剩余积分") != nil
    }
    static func cookieHeader() throws -> String {
        guard let password = MuseChromeSession.password(prompt: false) else { throw Failure.keychain }
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Google/Chrome/Default/Cookies")
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db); throw Failure.database
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 1000)
        var meta: OpaquePointer?; var version = 0
        if sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key='version'", -1, &meta, nil) == SQLITE_OK,
           sqlite3_step(meta) == SQLITE_ROW, let bytes = sqlite3_column_text(meta, 0) {
            version = Int(String(cString: bytes)) ?? 0
        }
        sqlite3_finalize(meta)
        guard version > 0 else { throw Failure.database }
        let sql = "SELECT host_key,name,encrypted_value,value FROM cookies WHERE host_key IN ('.workbuddy.cn','www.workbuddy.cn') AND name IN ('session','session_2','AUTH_SESSION_ID','KEYCLOAK_SESSION','KEYCLOAK_IDENTITY','tgw_l7_route') AND path='/' AND (expires_utc=0 OR expires_utc>(strftime('%s','now')+11644473600)*1000000) ORDER BY length(host_key) DESC"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw Failure.database }
        defer { sqlite3_finalize(statement) }
        var cookies: [String:String] = [:]
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            let host = String(cString: sqlite3_column_text(statement, 0))
            let name = String(cString: sqlite3_column_text(statement, 1))
            let count = Int(sqlite3_column_bytes(statement, 2))
            if cookies[name] == nil {
                if count > 3, let bytes = sqlite3_column_blob(statement, 2) {
                    cookies[name] = ChromiumCookieCipher.decrypt(Data(bytes: bytes, count: count), host: host, version: version, password: password)
                } else if let bytes = sqlite3_column_text(statement, 3) {
                    let value = String(cString: bytes)
                    if !value.isEmpty, !value.contains(";"), !value.contains("\r"), !value.contains("\n") { cookies[name] = value }
                }
            }
            step = sqlite3_step(statement)
        }
        guard step == SQLITE_DONE else { throw Failure.database }
        guard cookies["session"] != nil else { throw Failure.noSession }
        return ["session", "session_2", "tgw_l7_route", "AUTH_SESSION_ID", "KEYCLOAK_SESSION", "KEYCLOAK_IDENTITY"].compactMap { name in cookies[name].map { name + "=" + $0 } }.joined(separator: "; ")
    }
}
