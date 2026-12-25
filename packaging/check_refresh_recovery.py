#!/usr/bin/env python3
"""Check refresh recovery and diagnostics in a temporary cache, without accounts/network."""
import argparse
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--build-dir", type=pathlib.Path)
args = parser.parse_args()
BUILD = args.build_dir or pathlib.Path(subprocess.check_output(
    ["swift", "build", "--show-bin-path"], cwd=ROOT, text=True).strip())

SOURCE = r'''import Foundation
import FleetCore
import FleetAdapters

@MainActor final class AppSettings { let codexRefreshInterval: TimeInterval = 300 }
actor Sequence {
    var values: [ProviderQuotaSnapshot]
    init(_ values: [ProviderQuotaSnapshot]) { self.values = values }
    func next() -> ProviderQuotaSnapshot { values.removeFirst() }
}
struct Adapter: QuotaAdapter {
    let provider: Provider = .codex
    let sourceDescription = "offline"
    let sequence: Sequence
    func fetchSnapshot() async -> ProviderQuotaSnapshot { await sequence.next() }
}
@main struct Check {
    @MainActor static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-refresh-check-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let oldDate = Date().addingTimeInterval(-120), newDate = Date().addingTimeInterval(-30)
        let old = ProviderQuotaSnapshot(provider: .codex, windows: [.init(name: "5小时", usedPercent: 10, resetsAt: nil)], fetchedAt: oldDate, status: .ok, source: "offline")
        let failed = ProviderQuotaSnapshot(provider: .codex, windows: [], fetchedAt: Date(), status: .error, source: "offline", note: "网络请求超时，稍后自动重试")
        let fresh = ProviderQuotaSnapshot(provider: .codex, windows: [.init(name: "5小时", usedPercent: 42, resetsAt: nil)], fetchedAt: newDate, status: .ok, source: "offline")
        let settings = AppSettings(), adapter = Adapter(sequence: Sequence([old, failed, fresh]))
        let scheduler = RefreshScheduler(settings: settings, adapters: [adapter], cacheDirectoryURL: directory)
        await scheduler.refreshAll()
        try await Task.sleep(nanoseconds: 3_100_000_000)
        await scheduler.refreshAll()
        precondition(scheduler.snapshots[.codex]?.status == .error)
        precondition(scheduler.snapshots[.codex]?.windows == old.windows && scheduler.snapshots[.codex]?.fetchedAt == oldDate)
        let saved = try JSONDecoder().decode([String: ProviderQuotaSnapshot].self, from: Data(contentsOf: directory.appendingPathComponent("last-snapshots.json")))
        precondition(saved["codex"]?.status == .ok && saved["codex"]?.fetchedAt == oldDate)
        let statusURL = directory.appendingPathComponent("last-refresh-status.json")
        let attempts = try JSONSerialization.jsonObject(with: Data(contentsOf: statusURL)) as! [String: [String: Any]]
        precondition(attempts["codex"]?["status"] as? String == "error")
        precondition(attempts["codex"]?["note"] as? String == failed.note)
        precondition((attempts["codex"]?["checkedAt"] as? Double ?? 0) > oldDate.timeIntervalSinceReferenceDate)
        let restored = RefreshScheduler(settings: settings, adapters: [adapter], cacheDirectoryURL: directory)
        precondition(restored.snapshots[.codex]?.status == .stale && restored.snapshots[.codex]?.fetchedAt == oldDate)
        try await Task.sleep(nanoseconds: 3_100_000_000)
        await scheduler.refreshAll()
        precondition(scheduler.snapshots[.codex]?.status == .ok && scheduler.snapshots[.codex]?.fetchedAt == newDate)
        let recovered = try JSONDecoder().decode([String: ProviderQuotaSnapshot].self, from: Data(contentsOf: directory.appendingPathComponent("last-snapshots.json")))
        precondition(recovered["codex"]?.windows == fresh.windows && recovered["codex"]?.fetchedAt == newDate)
        let finalAttempts = try JSONSerialization.jsonObject(with: Data(contentsOf: statusURL)) as! [String: [String: Any]]
        precondition(finalAttempts["codex"]?["status"] as? String == "ok" && finalAttempts["codex"]?["note"] == nil)
        let privateMessage = "OFFLINE_PRIVATE_HEADER https://offline.invalid/?access_token=OFFLINE_SECRET"
        for code in [NSURLErrorTimedOut, NSURLErrorNotConnectedToInternet, NSURLErrorDNSLookupFailed,
                     NSURLErrorCannotConnectToHost, NSURLErrorSecureConnectionFailed, -9999] {
            let error = NSError(domain: NSURLErrorDomain, code: code, userInfo: [NSLocalizedDescriptionKey: privateMessage])
            let note = QuotaNetwork.failureNote(error)
            precondition(!note.contains("OFFLINE_PRIVATE") && !note.contains("access_token") && !note.contains("https://"))
        }
        print("PASS refresh failure retains quota/time; separate attempt diagnostics; restart restores old success; recovery updates both files; network notes omit raw errors/URLs")
    }
}
'''

with tempfile.TemporaryDirectory(prefix="fleet-refresh-recovery-") as directory:
    target = pathlib.Path(directory)
    source = target / "Check.swift"
    source.write_text(SOURCE)
    command = ["swiftc", "-parse-as-library", "-I", str(BUILD / "Modules"), str(source),
               str(ROOT / "Sources/FleetApp/RefreshScheduler.swift"),
               str(ROOT / "Sources/FleetAdapters/QuotaNetwork.swift")]
    command += [str(path) for name in ["FleetCore", "FleetAdapters"]
                for path in (BUILD / (name + ".build")).glob("*.swift.o")]
    command += ["-o", str(target / "check")]
    subprocess.run(command, cwd=ROOT, check=True)
    subprocess.run([str(target / "check")], cwd=ROOT, check=True, timeout=30)
