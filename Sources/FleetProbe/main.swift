import Foundation
import FleetCore
import FleetAdapters

/// 探针入口（main.swift 为顶层代码，不用 @main）：
///   swift run fleet-probe          → M1：读本机真实额度数据，打印 snapshot JSON（不含任何凭证）
///   swift run fleet-probe tasks    → M2 Phase 0：探测任务状态数据源（只读，只打印结构/元数据）
if CommandLine.arguments.contains("antigravity-tasks") {
    do {
        let reader = AntigravityTaskReader()
        let tasks = try await reader.read()
        let counts = Dictionary(grouping: tasks, by: { $0.state.rawValue }).mapValues { $0.count }
        print("Antigravity: \(tasks.count) sessions; states=\(counts); source=\(AntigravityTaskReader.source)")
        if let date = await reader.checkedAt { print("checkedAt=\(ISO8601DateFormatter().string(from: date))") }
    } catch { print("Antigravity task metadata unavailable") }
} else if CommandLine.arguments.contains("task-status") {
    for name in ["Codex", "cay", "cld", "Gemini", "Antigravity"] {
        do {
            let tasks: [AgentTaskRecord]
            switch name {
            case "Codex": tasks = try LocalTaskReader.codex()
            case "cay": tasks = try LocalTaskReader.cay()
            case "Gemini": tasks = try await GeminiTaskReader().read()
            case "Antigravity": tasks = try await AntigravityTaskReader().read()
            default: tasks = try ClaudeCLITaskReader.read()
            }
            let counts = Dictionary(grouping: tasks, by: { $0.state.rawValue }).mapValues { $0.count }
            print("\(name): \(tasks.count) sessions; states=\(counts); projectPaths=\(tasks.filter { !$0.projectPath.isEmpty }.count)")
            if CommandLine.arguments.contains("--details") {
                let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
                print(String(decoding: try encoder.encode(tasks.filter { $0.state.isActive }), as: UTF8.self))
            }
        } catch { print("\(name): task metadata unavailable") }
    }
} else if CommandLine.arguments.contains("tasks") {
    TaskProbe.run()
} else {
    if CommandLine.arguments.contains("--connect-gemini") {
        _ = await GeminiAdapter.authorizeAccess()
    }
    let adapters: [any QuotaAdapter] = [ClaudeAdapter(), CodexAdapter(), GeminiAdapter(), AntigravityAdapter(), GrokBotAdapter(), MuseAdapter(), WorkBuddyAdapter(), QwenWorkAdapter()]
    let requested = CommandLine.arguments.dropFirst().compactMap { Provider(rawValue: $0) }.first
    var snapshots: [ProviderQuotaSnapshot] = []
    for adapter in adapters where requested == nil || adapter.provider == requested {
        snapshots.append(await adapter.fetchSnapshot())
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    guard let data = try? encoder.encode(snapshots),
          let text = String(data: data, encoding: .utf8) else {
        fputs("fleet-probe: 编码 snapshot 失败\n", stderr)
        exit(1)
    }
    print(text)
}
