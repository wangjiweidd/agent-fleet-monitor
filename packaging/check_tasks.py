#!/usr/bin/env python3
"""Task adapter and observer checks using Command Line Tools only (no XCTest)."""
import importlib.util, json, pathlib, shutil, subprocess, tempfile, time
ROOT = pathlib.Path(__file__).resolve().parent.parent
BUILD = ROOT / ".build/arm64-apple-macosx/debug"

def swift_check(source, extras, objects=False, resources=False):
    with tempfile.TemporaryDirectory(prefix="fleet-task-check-") as tmp:
        file = pathlib.Path(tmp)/"Check.swift"; file.write_text(source)
        if resources:
            # Exercise the packaged resource resolver, rather than SwiftPM's build-path fallback.
            shutil.copytree(BUILD/"AgentFleetMonitor_FleetApp.bundle", pathlib.Path(tmp)/"AgentFleetMonitor_FleetApp.bundle")
        command = ["swiftc", "-parse-as-library", "-I", str(BUILD/"Modules"), str(file)]
        command += [str(x) for x in extras]
        if objects:
            for module in ("FleetCore", "FleetAdapters"):
                command += [str(x) for x in (BUILD/(module+".build")).glob("*.swift.o")]
        command += ["-o", tmp+"/check"]
        subprocess.run(command,check=True,cwd=ROOT)
        subprocess.run([tmp+"/check"],check=True,cwd=ROOT)

def check_process_output():
    source = r'''
import Foundation
enum TaskReadError: Error { case unavailable }
@main struct Check {
    static func main() {
        let output = """
          1001 ttys000 Sun Nov  8 16:57:12 2026     claude
          1002 ttys002 Sun Nov  8 16:57:12 2026     /bin/claude
          malformed
        """
        let records = ClaudeCLITaskReader.parseProcessSnapshot(output)
        precondition(records.count == 2)
        precondition(records.map { $0.executable } == ["claude", "/bin/claude"])
        precondition(records.map { $0.tty } == ["ttys000", "ttys002"])
        precondition(records[0].startedAt == records[1].startedAt)
        print("PASS native ps column padding and bare Claude process names")
    }
}
'''
    extras = [ROOT/"Sources/FleetAdapters/ClaudeCLITaskReader.swift"]
    extras += list((BUILD/"FleetCore.build").glob("*.swift.o"))
    swift_check(source, extras)

def check_adapters():
    tests = (ROOT/"Tests/FleetAdaptersTests/LocalTaskReaderTests.swift").read_text().replace("import XCTest", "import Foundation")
    assertions = r"""
class XCTestCase {}
func XCTAssertEqual<T: Equatable>(_ a: T, _ b: T, file: StaticString = #filePath, line: UInt = #line) {
    precondition(a == b, "Assertion failed at \(file):\(line)")
}
@main struct Check {
    static func main() throws {
        let tests = LocalTaskReaderTests()
        try tests.testCodexLatestTurnAndStaleExecution()
        try tests.testCayUsesIndependentDirectoryAndIDs()
        try tests.testClaudeCLIProcessesIncrementalRecordsAndInterruption()
        try tests.testClaudeMetadataNeverClaimsRunningAndHookPreservesTitle()
        try tests.testForeignHooksNeverBecomeClaudeTasks()
        try tests.testWorkBuddyAccountAutomationAndStateSelection()
        tests.testCurrentTaskSelectionPersistsUntilDismissed()
        tests.testDismissedTaskCanBeRestored()
        print("PASS task adapter fixtures")
    }
}
"""
    swift_check(tests+assertions, [], True)

def check_installer():
    source = r"""
import Foundation
@main struct Check {
    @MainActor static func main() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("settings.json")
        let original: [String: Any] = ["model":"keep", "hooks":["PreToolUse":[["matcher":"Bash", "hooks":[["type":"command", "command":"echo existing"]]]]]]
        try JSONSerialization.data(withJSONObject: original).write(to: file)
        try TaskHookInstaller.install(home: home)
        let first = try Data(contentsOf: file)
        try TaskHookInstaller.install(home: home)
        let second = try Data(contentsOf: file)
        precondition(first == second)
        let installed = try JSONSerialization.jsonObject(with: first) as! [String: Any]
        precondition(installed["model"] as? String == "keep")
        let hooks = installed["hooks"] as! [String: [[String: Any]]]
        precondition(hooks["PreToolUse"]!.count == 2)
        precondition(TaskHookInstaller.events.allSatisfy { hooks[$0] != nil })
        try TaskHookInstaller.disconnect(home: home)
        let disconnected = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        let remaining = disconnected["hooks"] as! [String: [[String: Any]]]
        precondition(remaining["PreToolUse"]!.count == 1)
        precondition((remaining["PreToolUse"]![0]["hooks"] as! [[String: Any]])[0]["command"] as? String == "echo existing")
        try Data("invalid json".utf8).write(to: file)
        do { try TaskHookInstaller.install(home: home); fatalError("Invalid settings accepted") } catch {}
        let invalid = try String(contentsOf: file, encoding: .utf8)
        precondition(invalid == "invalid json")
        print("PASS installer preservation, idempotence, disconnect, malformed configuration")
    }
}
"""
    swift_check(source, [ROOT/"Sources/FleetApp/TaskHookInstaller.swift", ROOT/"Sources/FleetApp/FleetResources.swift"], resources=True)

def check_hook():
    spec=importlib.util.spec_from_file_location("observer",ROOT/"Sources/FleetApp/Resources/claude-task-hook.py")
    observer=importlib.util.module_from_spec(spec);spec.loader.exec_module(observer)
    with tempfile.TemporaryDirectory() as tmp:
        root=pathlib.Path(tmp)
        payload={"session_id":"test", "cwd":"/project", "prompt":"PRIVATE", "tool_input":{"secret":"PRIVATE"}}
        for index,(event,state) in enumerate([("UserPromptSubmit","running"),("PermissionRequest","waitingApproval"),("Stop","completed"),("StopFailure","failed")]):
            observer.observe(dict(payload,hook_event_name=event),root,123,index+100)
            data=json.loads(next(root.glob("*.json")).read_text())
            assert data["state"]==state and "PRIVATE" not in json.dumps(data)
        observer.observe(dict(payload,hook_event_name="UserPromptSubmit"),root,123,99)
        assert json.loads(next(root.glob("*.json")).read_text())["state"]=="failed"
        observer.observe(dict(payload,hook_event_name="Notification",notification_type="permission_prompt"),root,123,200)
        assert json.loads(next(root.glob("*.json")).read_text())["state"]=="waitingApproval"
        observer.observe(dict(payload,hook_event_name="PreToolUse",tool_name="AskUserQuestion"),root,123,201)
        assert json.loads(next(root.glob("*.json")).read_text())["state"]=="waitingInput"
    print("PASS Claude hook transitions, stale ordering and private payload exclusion")

if __name__=="__main__":
    check_hook();check_process_output();check_adapters();check_installer()
