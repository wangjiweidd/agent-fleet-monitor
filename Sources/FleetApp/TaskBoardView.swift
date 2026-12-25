import AppKit
import FleetCore
import SwiftUI

struct TaskBoardView: View {
    @ObservedObject var monitor: TaskMonitor
    @State private var showRecent = false
    private var visible: [AgentTaskRecord] {
        showRecent ? monitor.tasks : monitor.currentTasks
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                FleetBrandLogo(size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Agent 任务").font(.system(size: 19, weight: .semibold))
                    Text("Codex · cay · cld · Gemini · Antigravity · WorkBuddy").font(.caption).foregroundStyle(FleetTheme.muted)
                }
                Spacer()
                Button("任务编排…") { WorkflowPanelController.shared.show() }
                Toggle("最近记录", isOn: $showRecent).toggleStyle(.checkbox)
                Button { Task { await monitor.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .help("刷新任务状态")
            }
            ForEach(monitor.issues, id: \.self) { Text($0).font(.caption).foregroundStyle(FleetTheme.warning) }
            if let undone = monitor.lastDismissed {
                HStack(spacing: 8) {
                    Text("已清除").font(.system(size: 12)).foregroundStyle(FleetTheme.muted)
                    Text(undone.title).font(.system(size: 12)).foregroundStyle(FleetTheme.text).lineLimit(1)
                    Spacer(minLength: 4)
                    Button("撤销") { monitor.undoDismiss() }
                        .font(.system(size: 12, weight: .medium))
                        .buttonStyle(.plain)
                        .help("恢复刚清除的任务")
                }
                .transition(.opacity)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if visible.isEmpty {
                        Text("当前没有保留的任务；开启“最近记录”查看已结束会话。")
                            .font(.callout).foregroundStyle(FleetTheme.muted).padding(20)
                    }
                    ForEach(visible) { task in
                        TaskListRow(task: task, onDismiss: showRecent ? nil : { monitor.dismiss(task) })
                            .padding(12).background { FleetGlassCard() }
                    }
                }.padding(3)
            }
            Text("本机每 5 秒检查 · Gemini／Antigravity 每 30 秒查询 · 状态待核实表示缺少新事件")
                .font(.system(size: 10)).foregroundStyle(FleetTheme.muted)
        }.padding(18).foregroundStyle(FleetTheme.text).background { FleetGlassPanel() }
        .frame(minWidth: 620, minHeight: 460)
        .onAppear { monitor.start() }
    }
}

@MainActor
final class TaskPanelController {
    static let shared = TaskPanelController()
    private var panel: NSPanel?
    func show() {
        if panel == nil {
            let new = NSPanel(contentRect: NSRect(x: 160, y: 180, width: 660, height: 560),
                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            new.title = "Agent 任务"; new.isReleasedWhenClosed = false; new.hidesOnDeactivate = false
            new.contentMinSize = NSSize(width: 620, height: 460)
            new.contentView = NSHostingView(rootView: TaskBoardView(monitor: .shared))
            panel = new
        }
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
