import Foundation

/// App-managed hook installation preserves all unrelated Claude settings and hooks.
@MainActor
enum TaskHookInstaller {
    static let events = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Notification", "Stop", "StopFailure", "SessionEnd"]
    static let filename = "claude-task-hook.py"
    static func install(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        guard let bundled = FleetResources.url("claude-task-hook", "py") else { throw CocoaError(.fileNoSuchFile) }
        let fm = FileManager.default
        let support = home.appendingPathComponent("Library/Application Support/AgentFleetMonitor")
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        let script = support.appendingPathComponent(filename)
        try Data(contentsOf: bundled).write(to: script, options: .atomic)
        let folder = home.appendingPathComponent(".claude")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("settings.json")
        let old = fm.fileExists(atPath: file.path) ? try Data(contentsOf: file) : Data("{}".utf8)
        guard var json = try JSONSerialization.jsonObject(with: old) as? [String: Any] else { throw CocoaError(.propertyListReadCorrupt) }
        if let hooks = json["hooks"], !(hooks is [String: Any]) { throw CocoaError(.propertyListReadCorrupt) }
        var hooks = json["hooks"] as? [String: Any] ?? [:]
        // Quote the path for a shell without expanding dollars/backticks in user directory names.
        let quoted = "'" + script.path.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
        let command = "/usr/bin/python3 " + quoted
        for event in events {
            if let value = hooks[event], !(value is [[String: Any]]) { throw CocoaError(.propertyListReadCorrupt) }
            var entries = hooks[event] as? [[String: Any]] ?? []
            let present = entries.contains { entry in
                (entry["hooks"] as? [[String: Any]] ?? []).contains { $0["command"] as? String == command }
            }
            if !present { entries.append(["matcher": "", "hooks": [["type": "command", "command": command, "timeout": 1]]]) }
            hooks[event] = entries
        }
        json["hooks"] = hooks
        let new = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        if old != new {
            // Backup stays inside the private .claude directory; never expose settings in logs.
            let backup = folder.appendingPathComponent("settings.agent-fleet-backup-\(UUID().uuidString).json")
            try old.write(to: backup, options: .withoutOverwriting)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
            try new.write(to: file, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }
    static func disconnect(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        let fm = FileManager.default
        let file = home.appendingPathComponent(".claude/settings.json")
        guard fm.fileExists(atPath: file.path) else { return }
        let old = try Data(contentsOf: file)
        guard var json = try JSONSerialization.jsonObject(with: old) as? [String: Any],
              var hooks = json["hooks"] as? [String: Any] else { throw CocoaError(.propertyListReadCorrupt) }
        let hadHooks = !hooks.isEmpty
        let path = home.appendingPathComponent("Library/Application Support/AgentFleetMonitor/" + filename).path
        let command = "/usr/bin/python3 '" + path.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
        for event in events {
            guard let entries = hooks[event] as? [[String: Any]] else { continue }
            let remaining = entries.compactMap { entry -> [String: Any]? in
                guard let list = entry["hooks"] as? [[String: Any]] else { return entry }
                let kept = list.filter { $0["command"] as? String != command }
                if kept.count == list.count { return entry }
                if kept.isEmpty { return nil }
                var value = entry; value["hooks"] = kept; return value
            }
            // Drop the key only when removing our entry emptied it; leave user-authored empty arrays alone.
            if remaining.isEmpty && !entries.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = remaining }
        }
        if hooks.isEmpty && hadHooks { json.removeValue(forKey: "hooks") } else { json["hooks"] = hooks }
        let new = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        guard old != new else { return }
        let backup = file.deletingLastPathComponent().appendingPathComponent("settings.agent-fleet-backup-\(UUID().uuidString).json")
        try old.write(to: backup, options: .withoutOverwriting)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
        try new.write(to: file, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

}
