import AppKit
import FleetCore
import Foundation

@main struct TaskNavigationCheck {
    @MainActor static func main() throws {
        let uuid = "11111111-2222-4333-8444-555555555555"
        func task(_ provider: Provider, _ source: String, _ id: String, desktop: String? = nil,
                  pid: Int32? = nil, tty: String? = nil) -> AgentTaskRecord {
            .init(id: id, provider: provider, title: "示例任务", projectPath: "", state: .running,
                  updatedAt: Date(), source: source, desktopSessionID: desktop, terminalTTY: tty, runnerPID: pid)
        }
        let codex = task(.codex, "codex-local-turns", "codex:" + uuid)
        precondition(TaskNavigation.destination(for: codex)?.absoluteString == "codex://threads/" + uuid)
        let cay = task(.codex, "codex-cay-local-turns", "cay:" + uuid)
        let cld = task(.claude, "claude-cli-sessions", "claude:" + uuid)
        precondition(TaskNavigation.canOpen(cay) && TaskNavigation.canOpen(cld))
        precondition(TaskNavigation.destination(for: cay) == nil && TaskNavigation.destination(for: cld) == nil)
        let desktopClaude = task(.claude, "claude-hooks", "claude:" + uuid, desktop: "local_" + uuid)
        precondition(TaskNavigation.destination(for: desktopClaude)?.absoluteString == "claude://code/continue?session=local_" + uuid)
        let workBuddy = task(.workBuddy, "workbuddy-local-sessions", "workbuddy:123456")
        precondition(TaskNavigation.destination(for: workBuddy)?.absoluteString == "workbuddy://chat/123456")
        let gemini = task(.gemini, "gemini-desktop-tasks", "gemini:scope:example_session-1", desktop: "example_session-1")
        precondition(TaskNavigation.destination(for: gemini)?.absoluteString == "googlegemini://conversation/example_session-1")
        let antigravity = task(.antigravity, "antigravity-desktop-tasks", "antigravity:scope:example")
        precondition(TaskNavigation.canOpen(antigravity) && TaskNavigation.destination(for: antigravity) == nil)
        precondition(TaskNavigation.help(for: antigravity).contains("具体会话需在 App 内选择"))
        for badID in ["../other", "a?prompt=test", "a/b", "a\nactivate", "", String(repeating: "a", count: 129)] {
            precondition(TaskNavigation.destination(for: task(.gemini, "gemini-desktop-tasks", "gemini:scope:" + badID, desktop: badID)) == nil)
            precondition(TaskNavigation.destination(for: task(.codex, "codex-local-turns", "codex:" + badID)) == nil)
            precondition(TaskNavigation.destination(for: task(.workBuddy, "workbuddy-local-sessions", "workbuddy:" + badID)) == nil)
        }
        precondition(TaskNavigation.destination(for: task(.gemini, "gemini-desktop-tasks", "gemini:scope:different", desktop: "example")) == nil)
        for badTTY in ["??", "", "/dev/tty", "ttys", "ttys１２３", "/dev/ttys0\nactivate", "ttys../../etc"] {
            precondition(TaskTerminalNavigation.normalizedTTY(badTTY) == nil)
        }
        precondition(TaskTerminalNavigation.normalizedTTY("ttys002") == "/dev/ttys002")
        precondition(TaskTerminalNavigation.normalizedTTY("/dev/ttys002") == "/dev/ttys002")
        print("PASS desktop routes, CLI isolation, invalid identifiers and TTY validation")

        let home = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let pid = Int32(CommandLine.arguments[2])!
        let cayTTY = CommandLine.arguments[3]
        let claudeTTY = CommandLine.arguments[4]
        let nativeStart = CommandLine.arguments[5]
        func checkTerminal(_ task: AgentTaskRecord, equals expected: String?) throws {
            let actual = try TaskTerminalNavigation.terminal(for: task, home: home)
            precondition(actual == expected, "Must resolve the live session, ignoring cached TTYs")
        }
        let liveCay = task(.codex, "codex-cay-local-turns", "cay:" + uuid, tty: "ttys99999")
        try checkTerminal(liveCay, equals: cayTTY)
        try checkTerminal(codex, equals: nil)
        let wrongOwner = task(.codex, "codex-cay-local-turns", "cay:aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee")
        try checkTerminal(wrongOwner, equals: nil)

        let registry = home.appendingPathComponent(".claude/sessions/\(pid).json")
        var metadata: [String: Any] = ["pid": pid, "sessionId": uuid, "procStart": nativeStart]
        func writeMetadata() throws { try JSONSerialization.data(withJSONObject: metadata).write(to: registry) }
        try writeMetadata()
        let liveClaude = task(.claude, "claude-cli-sessions", "claude:" + uuid, pid: pid, tty: "ttys99999")
        try checkTerminal(liveClaude, equals: claudeTTY)
        metadata["sessionId"] = "another-session"; try writeMetadata()
        try checkTerminal(liveClaude, equals: nil)
        metadata["sessionId"] = uuid; metadata["procStart"] = "Mon Jan 1 00:00:00 2001"; try writeMetadata()
        try checkTerminal(liveClaude, equals: nil)
        metadata.removeValue(forKey: "procStart"); try writeMetadata()
        try checkTerminal(liveClaude, equals: nil)
        try FileManager.default.removeItem(at: registry)
        try checkTerminal(liveClaude, equals: nil)
        print("PASS live session-lock ownership, current TTY, foreign process, changed session, PID reuse and closed session")
    }
}
