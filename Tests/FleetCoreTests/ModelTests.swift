import XCTest
@testable import FleetCore

final class ModelTests: XCTestCase {
    func testWindowUsedPercentLookup() {
        let snap = ProviderQuotaSnapshot(
            provider: .claude,
            windows: [QuotaWindow(name: "5小时", usedPercent: 58, resetsAt: nil)],
            fetchedAt: Date(), status: .ok, source: "local-file"
        )
        XCTAssertEqual(snap.usedPercent(for: "5小时"), 58)
        XCTAssertNil(snap.usedPercent(for: "周"))
    }

    func testRedactionMasks() {
        XCTAssertEqual(Redaction.mask("sk-ant-abcdef123456"), "sk-a••••56")
        XCTAssertEqual(Redaction.mask("short"), "••••")
    }

    func testSnapshotStatusValues() {
        XCTAssertEqual(SnapshotStatus.authRequired.rawValue, "authRequired")
        XCTAssertEqual(SnapshotStatus.stale.rawValue, "stale")
    }

    func testFailureKeepsPreviousValuesAndOriginalTime() {
        let oldTime = Date(timeIntervalSince1970: 1_700_000_000)
        let previous = ProviderQuotaSnapshot(
            provider: .codex,
            windows: [QuotaWindow(name: "5小时", usedPercent: 80, resetsAt: nil)],
            fetchedAt: oldTime, status: .ok, source: "api-undocumented"
        )
        let failure = ProviderQuotaSnapshot(
            provider: .codex, windows: [], fetchedAt: Date(),
            status: .authRequired, source: "api-undocumented", note: "登录已失效"
        )
        let displayed = failure.preservingAvailableData(from: previous)
        XCTAssertEqual(displayed.usedPercent(for: "5小时"), 80)
        XCTAssertEqual(displayed.fetchedAt, oldTime)
        XCTAssertEqual(displayed.status, .authRequired)
        XCTAssertEqual(displayed.note, "显示上次获取的数据；登录已失效")
    }

    func testFailureDoesNotBorrowAnotherProvidersValues() {
        let claude = ProviderQuotaSnapshot(
            provider: .claude,
            windows: [QuotaWindow(name: "5小时", usedPercent: 30, resetsAt: nil)],
            fetchedAt: Date(), status: .ok, source: "local-file"
        )
        let codex = ProviderQuotaSnapshot(
            provider: .codex, windows: [], fetchedAt: Date(),
            status: .error, source: "api-undocumented"
        )
        XCTAssertTrue(codex.preservingAvailableData(from: claude).windows.isEmpty)
    }
}
