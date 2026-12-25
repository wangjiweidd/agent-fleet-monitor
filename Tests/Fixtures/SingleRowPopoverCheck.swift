import AppKit
import CoreGraphics
import FleetCore
import SwiftUI

// The real views render with isolated display data; no adapter, account or task file is read.
@MainActor final class AppSettings: ObservableObject {
    @Published var remainingWarnThreshold = 15.0
    @Published var autoRefreshEnabled = false
}
@MainActor final class RefreshScheduler: ObservableObject {
    @Published var snapshots: [Provider: ProviderQuotaSnapshot] = [:]
    @Published var dailyCredits: [Provider: DailyCreditStatus] = [.workBuddy: .init(.claimed), .qwenWork: .init(.unavailable)]
    @Published var claimingCredits = Set<Provider>()
    @Published var isRefreshing = false
    func setAutoRefresh(_ enabled: Bool) {}
    func refreshAll() async {}
    func refreshDailyCredits() async {}
    func claimDailyCredit(for provider: Provider) async -> DailyCreditStatus { fatalError("Preview must never claim credits") }
}
@MainActor final class TaskMonitor: ObservableObject {
    static let shared = TaskMonitor()
    @Published var currentTasks: [AgentTaskRecord] = []
    @Published var checkedAt: Date? = Date()
    @Published var issues: [String] = []
    @Published var lastDismissed: AgentTaskRecord?
    func start() {}
    func dismiss(_ task: AgentTaskRecord) {
        lastDismissed = task
        currentTasks.removeAll { $0.id == task.id }
    }
    func undoDismiss() {
        guard let task = lastDismissed else { return }
        currentTasks.append(task)
        lastDismissed = nil
    }
}
@MainActor final class TaskPanelController {
    static let shared = TaskPanelController()
    func show() {}
}
@MainActor final class WorkflowPanelController {
    static let shared = WorkflowPanelController()
    func show() {}
}
@MainActor final class SettingsPanelController {
    static let shared = SettingsPanelController()
    func show(scheduler: RefreshScheduler, settings: AppSettings, sourceWindow: NSWindow? = nil) {}
}

@main struct Check {
    @MainActor static func captureGlass(scheduler: RefreshScheduler, settings: AppSettings, output: URL) throws {
        guard CGPreflightScreenCaptureAccess(), let screen = NSScreen.main else {
            print("SKIP live backdrop capture: screen capture is not already authorized")
            return
        }
        for dark in [false, true] {
            let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let backdrop = NSWindow(contentRect: NSRect(x: screen.visibleFrame.midX - 550, y: screen.visibleFrame.midY - 320, width: 1100, height: 640),
                                    styleMask: [.borderless], backing: .buffered, defer: false)
            backdrop.isReleasedWhenClosed = false
            backdrop.appearance = appearance
            let backdropView = ZStack {
                Color(red: dark ? 0.16 : 0.89, green: dark ? 0.19 : 0.90, blue: dark ? 0.25 : 0.95)
                HStack(spacing: 70) {
                    Circle().fill(.cyan.opacity(0.8)).frame(width: 260, height: 260)
                    RoundedRectangle(cornerRadius: 50).fill(.purple.opacity(0.65)).frame(width: 280, height: 500).rotationEffect(.degrees(25))
                    Circle().fill(.orange.opacity(0.7)).frame(width: 260, height: 260)
                }
            }
            backdrop.contentView = NSHostingView(rootView: backdropView)
            let content = MenuBarView().environmentObject(settings).environmentObject(scheduler)
                .environment(\.colorScheme, dark ? .dark : .light)
            let hosting = NSHostingView(rootView: content)
            hosting.appearance = appearance
            let size = hosting.fittingSize
            let pane = NSWindow(contentRect: NSRect(origin: .init(x: backdrop.frame.minX + 10, y: backdrop.frame.minY + 30), size: size),
                                styleMask: [.borderless], backing: .buffered, defer: false)
            pane.isReleasedWhenClosed = false
            pane.isOpaque = false
            pane.backgroundColor = .clear
            pane.appearance = appearance
            pane.contentView = hosting
            defer { pane.close(); backdrop.close() }
            backdrop.orderFrontRegardless()
            pane.order(.above, relativeTo: backdrop.windowNumber)
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", String(pane.windowNumber), output.appendingPathComponent(dark ? "glass-dark.png" : "glass-light.png").path]
            try capture.run(); capture.waitUntilExit()
            guard capture.terminationStatus == 0 else { throw NSError(domain: "LiveGlassCapture", code: Int(capture.terminationStatus)) }
            print("PASS live \(dark ? "dark" : "light") backdrop capture: isolated shapes behind the production pane")
        }
    }
    @MainActor static func pump() { RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
    @MainActor static func click(_ window: NSWindow, at point: NSPoint) {
        let events = [NSEvent.EventType.leftMouseDown, .leftMouseUp].map { type in
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        // Preserve local fixture coordinates when AppKit converts a queued synthetic release.
        // The segmented control tracks that queued release synchronously.
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { event in
            event.windowNumber == window.windowNumber && event.eventNumber == 1 ? events[1] : event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        NSApp.postEvent(events[1], atStart: true)
        NSApp.sendEvent(events[0])
        if let release = NSApp.nextEvent(matching: .leftMouseUp, until: Date().addingTimeInterval(0.3), inMode: .default, dequeue: true) {
            NSApp.sendEvent(release)
        }
        pump()
    }
    @MainActor static func render() throws {
        setbuf(stdout, nil)
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let settings = AppSettings(), scheduler = RefreshScheduler()
        let now = Date()
        // Display deduplication must not merge quotas, near times, estimates or unknown resets.
        let resetFixtures: [QuotaWindow] = [
            .init(name: "示例 A", usedPercent: 10, resetsAt: now),
            .init(name: "示例 B", usedPercent: 90, resetsAt: now),
            .init(name: "示例 C", usedPercent: 20, resetsAt: now.addingTimeInterval(0.25)),
            .init(name: "示例 D", usedPercent: 30, resetsAt: nil),
            .init(name: "示例 E", usedPercent: 40, resetsAt: nil),
            .init(name: "示例 F", usedPercent: 50, resetsAt: now, resetsAtIsEstimate: true)
        ]
        let resetSections = ModelResetSection.make(resetFixtures)
        let sharedSections = resetSections.filter(\.sharesReset)
        precondition(sharedSections.count == 1 && sharedSections[0].windows.map(\.usedPercent) == [10, 90])
        precondition(resetSections.count == 4 && resetSections.reduce(0) { $0 + $1.windows.count } == 6)
        precondition(resetSections.filter { $0.id.reset == nil }.allSatisfy { !$0.sharesReset })
        precondition(resetSections.contains { $0.id.estimated && $0.windows.count == 1 })
        print("PASS exact reset grouping, independent quotas, near dates, estimates and missing resets")
        let groupedModels: [QuotaWindow] = [
            .init(name: "Gemini 示例轻量", usedPercent: 10, resetsAt: now.addingTimeInterval(3600)),
            .init(name: "Gemini 示例长窗", usedPercent: 0, resetsAt: now.addingTimeInterval(259200)),
            .init(name: "Gemini 示例推理", usedPercent: 10, resetsAt: now.addingTimeInterval(3600)),
            .init(name: "Orchestrator (示例轻量)", usedPercent: 10, resetsAt: now.addingTimeInterval(3600)),
            .init(name: "Orchestrator (示例长窗)", usedPercent: 0, resetsAt: now.addingTimeInterval(259200)),
            .init(name: "Gemini 示例速读", usedPercent: 10, resetsAt: now.addingTimeInterval(3600)),
            .init(name: "Claude 示例大型", usedPercent: 0, resetsAt: now.addingTimeInterval(10800)),
            .init(name: "Claude 示例快速", usedPercent: 0, resetsAt: now.addingTimeInterval(10800)),
            .init(name: "GPT-OSS 示例开放", usedPercent: 0, resetsAt: now.addingTimeInterval(10800))
        ]
        let summaryGroups: [QuotaGroup] = [
            .init(name: "示例模型组 A", windows: [.init(name: "周", usedPercent: 6, resetsAt: now.addingTimeInterval(600_000)), .init(name: "5小时", usedPercent: 21, resetsAt: now.addingTimeInterval(15_480))], modelNames: ["示例轻量", "示例长窗", "示例推理", "示例速读", "示例多模态"]),
            .init(name: "示例模型组 B", windows: [.init(name: "周", usedPercent: 0, resetsAt: now.addingTimeInterval(604_800)), .init(name: "5小时", usedPercent: 0, resetsAt: now.addingTimeInterval(18_000))], modelNames: ["示例大型", "示例快速", "示例开放"])
        ]
        func quota(_ provider: Provider, _ windows: [QuotaWindow], status: SnapshotStatus = .ok, note: String? = nil, includeSummary: Bool = true) -> ProviderQuotaSnapshot {
            .init(provider: provider, windows: windows, fetchedAt: status == .ok ? now : now.addingTimeInterval(-900), status: status, source: "isolated-ui-fixture", note: note,
                  quotaGroups: provider == .antigravity && includeSummary ? summaryGroups : nil)
        }
        scheduler.snapshots = [
            .codex: quota(.codex, [.init(name: "5小时", usedPercent: 0, resetsAt: now.addingTimeInterval(16_860)), .init(name: "周", usedPercent: 0, resetsAt: now.addingTimeInterval(457_200))]),
            .gemini: quota(.gemini, [.init(name: "5小时", usedPercent: 0, resetsAt: now.addingTimeInterval(7_200)), .init(name: "周", usedPercent: 62, resetsAt: now.addingTimeInterval(172_800))]),
            .antigravity: quota(.antigravity, groupedModels),
            .muse: quota(.muse, [.init(name: "周", usedPercent: 2, resetsAt: now.addingTimeInterval(489_600)), .init(name: "额外额度", usedPercent: nil, resetsAt: nil, remainingAmountText: "120 亿 token")]),
            .grokBot: quota(.grokBot, [.init(name: "周", usedPercent: 12, resetsAt: now.addingTimeInterval(172_800))]),
            .workBuddy: quota(.workBuddy, [.init(name: "积分", usedPercent: nil, resetsAt: nil, remainingAmountText: "5,185.03")]),
            .qwenWork: quota(.qwenWork, [.init(name: "积分", usedPercent: nil, resetsAt: nil, remainingAmountText: "900.25")]),
        ]
        let titles = ["改版项目在作品集里的展示视频", "技能文档检查与验证安排", "执行预发布验证", "检查多个终端运行状态", "修复开发空间的访问权限", "整理素材与逐字字幕时间", "检查设计系统里的工具接入", "更新项目里的自动检查流程", "核对视频的关键帧与安全框", "更新已完成任务的工作摘录", "检查导出结果与配音同步", "整理工作区内的旧文件"]
        TaskMonitor.shared.currentTasks = titles.enumerated().map { index, title in
            let cli = index == 0 || index == 1
            let antigravity = index >= 10
            return AgentTaskRecord(id: "fixture-\(index)", provider: cli ? .claude : antigravity ? .antigravity : index == 4 ? .gemini : .codex, title: title,
                projectPath: "/isolated-preview", state: index == 0 ? .failed : index == 1 ? .waitingInput : index < 5 ? .running : antigravity ? .idle : .completed,
                updatedAt: now, source: cli ? "claude-cli-sessions" : antigravity ? "antigravity-desktop-tasks" : index == 4 ? "gemini-desktop-tasks" : index == 3 ? "codex-cay-local-turns" : "codex-local-turns",
                activity: index == 0 ? "最近请求失败，工作摘录已保存在本地" : index == 1 ? "文档检查已完成，等待下一步确认" : "正在检查素材、执行命令并核对最新工作记录",
                terminalTTY: cli ? index == 0 ? "ttys000" : "ttys002" : nil)
        }
        let normalSnapshots = scheduler.snapshots
        let normalTasks = TaskMonitor.shared.currentTasks
        let heightBudget = min(CGFloat(1000), (NSScreen.main?.visibleFrame.height ?? 840) - 48)
        var oversized: [String] = []
        let scenarios = ProcessInfo.processInfo.environment["FLEET_LAYOUT_SCENARIOS"]?.split(separator: ",").map(String.init)
            ?? ["light", "dark", "shared-resets", "weekly-low", "weekly-missing-reset", "legacy-quota", "legacy-long-models", "legacy-groups", "long-members", "dark-long-members", "low", "dark-low", "error", "dark-error", "long-models", "divergent", "busy-tasks", "tasks", "empty", "loading", "claiming", "dark-claiming", "long-task-titles", "dark-long-task-titles"]
        for scenario in scenarios {
            let dark = scenario.hasPrefix("dark")
            scheduler.snapshots = normalSnapshots
            scheduler.dailyCredits = [.workBuddy: .init(.claimed), .qwenWork: .init(.unavailable)]
            scheduler.claimingCredits = []
            TaskMonitor.shared.currentTasks = normalTasks
            TaskMonitor.shared.checkedAt = now
            if scenario == "empty" || scenario == "loading" { TaskMonitor.shared.currentTasks = [] }
            if scenario == "loading" { scheduler.snapshots = [:]; TaskMonitor.shared.checkedAt = nil }
            if scenario == "legacy-quota" {
                scheduler.snapshots[.antigravity] = quota(.antigravity, groupedModels, includeSummary: false)
            }
            if scenario == "weekly-low" || scenario == "weekly-missing-reset" {
                let pools = summaryGroups.map { group in
                    QuotaGroup(name: group.name, windows: group.windows.map { window in
                        QuotaWindow(name: window.name, usedPercent: window.name == "周" && scenario == "weekly-low" ? 100 : 0,
                                    resetsAt: scenario == "weekly-missing-reset" ? nil : window.resetsAt)
                    }, modelNames: group.modelNames)
                }
                scheduler.snapshots[.antigravity] = .init(provider: .antigravity, windows: groupedModels, fetchedAt: now, status: .ok, source: "isolated-ui-fixture", quotaGroups: pools)
            }
            if scenario == "legacy-groups" || scenario.hasSuffix("long-members") {
                let pools = summaryGroups.map { group in
                    QuotaGroup(name: group.name, windows: group.windows, modelNames: scenario == "legacy-groups" ? nil : (1...5).map {
                        "示例模型 \($0) · 扩展上下文与高级推理档位"
                    })
                }
                scheduler.snapshots[.antigravity] = .init(provider: .antigravity, windows: groupedModels, fetchedAt: now, status: .ok, source: "isolated-ui-fixture", quotaGroups: pools)
                if scenario.hasSuffix("long-members") {
                    TaskMonitor.shared.currentTasks = normalTasks.map { task in var active = task; active.state = .running; return active }
                }
            }
            if scenario == "shared-resets" {
                scheduler.snapshots[.antigravity] = quota(.antigravity, (0..<8).map { index in
                    .init(name: "示例模型 \(index + 1)", usedPercent: Double(index * 9),
                          resetsAt: now.addingTimeInterval(index < 5 ? 3600 : 10800))
                })
                precondition(ModelResetSection.make(scheduler.snapshots[.antigravity]!.windows).filter(\.sharesReset).count == 2)
            }
            if scenario == "busy-tasks" || scenario.hasSuffix("long-models") || scenario == "divergent" {
                TaskMonitor.shared.currentTasks = normalTasks.map { task in var active = task; active.state = .running; return active }
            }
            if scenario.hasSuffix("long-task-titles") {
                TaskMonitor.shared.currentTasks = normalTasks.map { task in
                    var copy = task; copy.state = .running
                    copy.title = "检查长任务标题在多列界面中的阅读效果，核对交付材料与多轮修改后的完整内容"
                    return copy
                }
            }
            if scenario.hasSuffix("mixed-tasks") {
                TaskMonitor.shared.currentTasks = normalTasks.enumerated().map { index, task in
                    var copy = task; if !index.isMultiple(of: 3) { copy.activity = nil }; return copy
                }
            }
            if scenario == "divergent" {
                let models = groupedModels.enumerated().map { index, window in
                    QuotaWindow(name: window.name, usedPercent: Double(index * 7), resetsAt: now.addingTimeInterval(Double(index + 1) * 3600))
                }
                scheduler.snapshots[.antigravity] = quota(.antigravity, models)
            }
            if scenario.hasSuffix("long-models") {
                scheduler.snapshots[.antigravity] = quota(.antigravity, (1...9).map {
                    .init(name: "示例模型 \($0) · 扩展上下文与高级推理档位", usedPercent: Double($0 * 5), resetsAt: now.addingTimeInterval(Double($0) * 3600))
                }, includeSummary: scenario != "legacy-long-models")
            }
            if scenario.hasSuffix("claiming") {
                scheduler.claimingCredits = [.workBuddy]
                scheduler.dailyCredits[.workBuddy] = .init(.available)
            }
            if scenario.hasSuffix("low") && scenario != "weekly-low" {
                scheduler.snapshots[.codex] = quota(.codex, [.init(name: "5小时", usedPercent: 91, resetsAt: now.addingTimeInterval(16_860)), .init(name: "周", usedPercent: 100, resetsAt: now.addingTimeInterval(457_200))])
                scheduler.snapshots[.grokBot] = quota(.grokBot, [.init(name: "周", usedPercent: 82, resetsAt: now.addingTimeInterval(172_800))])
                scheduler.snapshots[.gemini] = quota(.gemini, [.init(name: "5小时", usedPercent: 30, resetsAt: now.addingTimeInterval(7_200)), .init(name: "周", usedPercent: 100, resetsAt: now.addingTimeInterval(172_800))])
                scheduler.snapshots[.antigravity] = quota(.antigravity, [.init(name: "示例模型 A", usedPercent: 100, resetsAt: now.addingTimeInterval(3600)), .init(name: "示例模型 B", usedPercent: 99.5, resetsAt: now.addingTimeInterval(7200))])
            }
            if scenario.hasSuffix("error") {
                scheduler.snapshots[.workBuddy] = quota(.workBuddy, [.init(name: "积分", usedPercent: nil, resetsAt: nil, remainingAmountText: "1,234,567.89")], status: .error,
                    note: "网络请求暂不可用，保留之前成功获取的额度；此处是用于检查窄卡片长错误信息的隔离演示内容。")
                scheduler.dailyCredits[.qwenWork] = .init(.unavailable)
                scheduler.snapshots[.gemini] = quota(.gemini, [.init(name: "5小时", usedPercent: 12, resetsAt: now.addingTimeInterval(-3600)), normalSnapshots[.gemini]!.windows[1]], status: .authRequired,
                    note: "请在设置中连接 Gemini，授权钥匙串访问")
                scheduler.snapshots[.antigravity] = quota(.antigravity, normalSnapshots[.antigravity]!.windows, status: .unavailable,
                    note: "请保持 Antigravity App 运行，额度将在后台自动读取")
            }
            let view = MenuBarView(tasksExpanded: ["tasks", "busy-tasks", "long-models", "legacy-long-models", "divergent"].contains(scenario) || scenario.hasSuffix("long-members") || scenario.hasSuffix("long-task-titles") || scenario.hasSuffix("mixed-tasks"))
                .environmentObject(settings).environmentObject(scheduler)
                .environment(\.colorScheme, dark ? .dark : .light)
            // ImageRenderer cannot draw AppKit controls/materials and substitutes a warning image.
            // Host the production view in an offscreen window so AppKit renders those layers too.
            let hosting = NSHostingView(rootView: view)
            let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            hosting.appearance = appearance
            let size = hosting.fittingSize
            // Native interaction checks use a key-capable panel and the application's event loop.
            let window = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = appearance
            window.contentView = hosting
            window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
                fatalError("Native preview rendering failed")
            }
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("PNG encoding failed") }
            precondition(abs(size.width - FleetPanelLayout.width) < 1, "Popover must use the shared panel width")
            if size.height >= heightBudget { oversized.append("\(scenario): \(size.height)") }
            try png.write(to: output.appendingPathComponent(scenario + ".png"))
            print("\(size.height < heightBudget ? "PASS" : "FAIL") \(scenario): \(size), 7 quota sources, 12 task fixtures")
            if scenario == "light" {
                let collapsed = hosting.fittingSize.height
                // Send native mouse events to the real task disclosure and scope picker.
                click(window, at: NSPoint(x: 350, y: 44))
                let tasks = hosting.fittingSize.height
                precondition(tasks > collapsed + 100, "Collapsed task summary must expand on click")
                window.setContentSize(hosting.fittingSize); pump()
                click(window, at: NSPoint(x: hosting.bounds.width - 80, y: tasks - (collapsed - 44)))
                precondition(hosting.fittingSize.height > tasks + 40, "Recent scope must reveal completed records")
                window.setContentSize(hosting.fittingSize); pump()
                click(window, at: NSPoint(x: 350, y: hosting.fittingSize.height - (collapsed - 44)))
                precondition(abs(hosting.fittingSize.height - collapsed) < 1, "Task disclosure must also collapse the records")
                window.setContentSize(hosting.fittingSize); pump()
                for x in [CGFloat(34), CGFloat(250)] {
                    click(window, at: NSPoint(x: x, y: 44))
                    precondition(hosting.fittingSize.height > collapsed + 100, "Arrow and count must reopen tasks")
                    window.setContentSize(hosting.fittingSize); pump()
                    click(window, at: NSPoint(x: 350, y: hosting.fittingSize.height - (collapsed - 44)))
                    precondition(abs(hosting.fittingSize.height - collapsed) < 1, "Repeated clicks must collapse tasks")
                    window.setContentSize(hosting.fittingSize); pump()
                }
                print("PASS native task disclosure, recent-record scope and collapse; preview never claims credits")
            }
            window.close()
        }
        scheduler.snapshots = normalSnapshots
        TaskMonitor.shared.currentTasks = normalTasks
        try captureGlass(scheduler: scheduler, settings: settings, output: output)
        precondition(oversized.isEmpty, "Quotas and twelve tasks must fit within \(heightBudget)pt: \(oversized)")
    }
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        DispatchQueue.main.async {
            do { try render() } catch { fatalError("Preview failed: \(error)") }
            app.stop(nil)
        }
        app.run()
    }
}
