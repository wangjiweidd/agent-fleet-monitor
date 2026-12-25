import XCTest
@testable import FleetAdapters

/// 全部用脱敏 fixture（Tests/FleetAdaptersTests/Fixtures/），不含真实凭证。
final class AdapterParseTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
            XCTFail("fixture 缺失: \(name)")
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }

    func testClaudeParse() throws {
        let parsed = ClaudeAdapter.parse(data: try fixture("claude-plan-usage-v2"))
        XCTAssertEqual(parsed?.fiveHourPercent, 0)
        XCTAssertEqual(parsed?.sevenDayPercent, 58)
        XCTAssertNotNil(parsed?.sampledAt)
    }

    func testClaudeSnapshotReportsActualSampleTime() async throws {
        guard let url = Bundle.module.url(
            forResource: "claude-plan-usage-v2", withExtension: "json", subdirectory: "Fixtures"
        ) else { throw CocoaError(.fileNoSuchFile) }
        let snapshot = await ClaudeAdapter(historyURL: url).fetchSnapshot()
        XCTAssertEqual(snapshot.fetchedAt, Date(timeIntervalSince1970: 1_759_267_800))
        XCTAssertEqual(snapshot.status, .stale)
    }

    func testCodexParsePrimarySecondary() throws {
        let windows = CodexAdapter.parse(data: try fixture("codex-wham-primary-5h"))
        XCTAssertEqual(windows?.count, 2)
        XCTAssertEqual(windows?[0].name, "5小时")
        XCTAssertEqual(windows?[1].name, "周")
        XCTAssertNotNil(windows?[0].resetsAt)
    }

    func testCodexParseSwappedWindows() throws {
        // 接口方偶尔调换 primary/secondary，窗口识别必须只看秒数
        let windows = CodexAdapter.parse(data: try fixture("codex-wham-swapped"))
        XCTAssertEqual(windows?.first(where: { $0.name == "5小时" })?.usedPercent, 32)
        XCTAssertEqual(windows?.first(where: { $0.name == "周" })?.usedPercent, 61)
    }

    func testCodexReadTokenBothShapes() throws {
        let nested = try fixture("codex-auth-nested")
        let flat = try fixture("codex-auth-flat")
        let url1 = FileManager.default.temporaryDirectory.appendingPathComponent("auth-nested.json")
        let url2 = FileManager.default.temporaryDirectory.appendingPathComponent("auth-flat.json")
        try nested.write(to: url1)
        try flat.write(to: url2)
        XCTAssertEqual(CodexAdapter.readToken(from: url1), "TEST_TOKEN_NESTED")
        XCTAssertEqual(CodexAdapter.readToken(from: url2), "TEST_TOKEN_FLAT")
        XCTAssertNil(CodexAdapter.readToken(from: url2.appendingPathExtension("missing")))
    }
}
