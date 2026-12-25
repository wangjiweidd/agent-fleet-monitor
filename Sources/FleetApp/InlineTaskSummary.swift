import FleetCore
import SwiftUI

/// Follow-up work is the default; recent records remain available without crowding the first view.
struct InlineTaskSummary: View {
    @ObservedObject var monitor: TaskMonitor
    @State private var page = 0
    @State var showRecent = false
    @Binding var expanded: Bool
    private let pageSize = FleetPanelLayout.tasksPerPage
    private var followUp: [AgentTaskRecord] {
        monitor.currentTasks.filter { $0.state.isActive || $0.state.needsAttention || $0.state == .unknown }
    }
    private var needsAttentionCount: Int { monitor.currentTasks.filter { $0.state.needsAttention }.count }
    private var candidates: [AgentTaskRecord] {
        (showRecent ? monitor.currentTasks : followUp).sorted {
            let a = priority($0.state), b = priority($1.state)
            return a == b ? $0.updatedAt > $1.updatedAt : a < b
        }
    }
    private var pages: Int { max(1, (candidates.count + pageSize - 1) / pageSize) }
    private var visible: [AgentTaskRecord] {
        Array(candidates.dropFirst(min(page, pages - 1) * pageSize).prefix(pageSize))
    }
    private var actionableVisible: [AgentTaskRecord] {
        visible.prefix(while: { $0.state.isActive || $0.state.needsAttention || $0.state == .unknown })
    }
    private var settledVisible: [AgentTaskRecord] {
        Array(visible.dropFirst(actionableVisible.count))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(FleetTheme.muted)
                        Text("任务").font(.system(size: 16, weight: .semibold))
                        if monitor.checkedAt == nil {
                            Text("正在读取…").font(.system(size: 11)).foregroundStyle(FleetTheme.muted)
                        } else {
                            HStack(spacing: 8) {
                                if needsAttentionCount > 0 {
                                    Text("\(needsAttentionCount) 项需处理")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(FleetTheme.warning)
                                }
                                Text("\(followUp.count) 待跟进 · \(monitor.currentTasks.count) 近期")
                                    .font(.system(size: 11)).foregroundStyle(FleetTheme.muted)
                            }
                        }
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity, minHeight: 28)
                        .contentShape(Rectangle())
                }.accessibilityLabel(expanded ? "收起任务" : "展开任务")
                    .buttonStyle(FleetTaskDisclosureStyle())
                    .help(expanded ? "点击收起任务" : "点击展开任务")
                if expanded {
                    Picker("任务范围", selection: $showRecent) {
                        Text("待跟进").tag(false)
                        Text("最近两周").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().controlSize(.regular).frame(width: 200)
                }
                if expanded && pages > 1 {
                    Button { page = max(0, page - 1) } label: { Image(systemName: "chevron.left").frame(width: 28, height: 28) }
                        .disabled(page == 0).help("上一组任务")
                    Text("\(min(page + 1, pages))/\(pages)").font(.system(size: 11)).monospacedDigit().foregroundStyle(FleetTheme.muted)
                    Button { page = min(pages - 1, page + 1) } label: { Image(systemName: "chevron.right").frame(width: 28, height: 28) }
                        .disabled(page >= pages - 1).help("下一组任务")
                }
            }.buttonStyle(.plain)
            if expanded {
                if visible.isEmpty {
                    Text(monitor.checkedAt == nil ? "正在读取任务…" : showRecent ? "最近两周没有保留的任务" : "暂无待跟进任务，可切换到最近查看已有记录")
                        .font(.system(size: 12)).foregroundStyle(FleetTheme.muted).padding(.vertical, 12)
                } else {
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: FleetPanelLayout.taskColumns)
                    if !actionableVisible.isEmpty {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(actionableVisible) { task in TaskTile(task: task, onDismiss: { monitor.dismiss(task) }) }
                        }
                    }
                    // A quiet full-width band separates items needing action from finished/idle ones.
                    if !actionableVisible.isEmpty && !settledVisible.isEmpty {
                        HStack(spacing: 8) {
                            Rectangle().fill(FleetTheme.muted.opacity(0.16)).frame(height: 0.5)
                            Text("已处理").font(.system(size: 11)).foregroundStyle(FleetTheme.placeholder)
                            Rectangle().fill(FleetTheme.muted.opacity(0.16)).frame(height: 0.5)
                        }
                        .accessibilityHidden(true)
                    }
                    if !settledVisible.isEmpty {
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(settledVisible) { task in TaskTile(task: task, onDismiss: { monitor.dismiss(task) }) }
                        }
                    }
                }
            }
            if let undone = monitor.lastDismissed {
                HStack(spacing: 8) {
                    Text("已清除").font(.system(size: 11)).foregroundStyle(FleetTheme.muted)
                    Text(undone.title).font(.system(size: 11)).foregroundStyle(FleetTheme.text).lineLimit(1)
                    Spacer(minLength: 4)
                    Button("撤销") { monitor.undoDismiss() }
                        .font(.system(size: 11, weight: .medium))
                        .buttonStyle(.plain)
                        .help("恢复刚清除的任务")
                        .accessibilityLabel("撤销清除：\(undone.title)")
                }
                .transition(.opacity)
            }
            if !monitor.issues.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 11, weight: .medium)).accessibilityHidden(true)
                    Text(expanded ? monitor.issues.joined(separator: "；") : "部分任务来源暂不可读，展开查看")
                        .font(.system(size: 11)).lineLimit(2)
                }.foregroundStyle(FleetTheme.warning).padding(.top, 2)
                    .help(monitor.issues.joined(separator: "；"))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(FleetTheme.text)
        .background { FleetQuotaSurface(tint: FleetTheme.surfaceAccent.opacity(0.24), radius: 16) }
        .onChange(of: pages) { _, count in page = min(page, count - 1) }
        .onChange(of: showRecent) { _, _ in page = 0 }
        .onAppear { monitor.start() }
    }
    private func priority(_ state: AgentTaskState) -> Int {
        if state.needsAttention { return 0 }
        if state.isActive { return 1 }
        if state == .unknown { return 2 }
        return 3
    }
}

/// Keep the disclosure's full row clickable, including the count and empty label space.
private struct FleetTaskDisclosureStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background(configuration.isPressed ? FleetTheme.muted.opacity(0.06) : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
    }
}

/// The original session title is the task name; project folders are not substituted.
struct TaskListRow: View {
    let task: AgentTaskRecord
    var onDismiss: (() -> Void)? = nil
    var navigate: @MainActor (AgentTaskRecord) async -> String? = TaskNavigation.open
    @State private var hovered = false
    @FocusState private var clearFocused: Bool
    @State private var navigationFailed = false
    @State private var navigationMessage = ""
    @State private var opening = false
    private var appName: String { task.sourceDisplayName }
    private var displayTitle: String {
        task.source == "claude-hooks" && task.title == "Claude Code 会话" ? "任务名称暂未读取" : task.title
    }
    var body: some View {
        HStack(spacing: 4) {
            Group {
                if TaskNavigation.canOpen(task) {
                    Button(action: openTask) { rowContent.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .disabled(opening)
                        .accessibilityLabel("打开 \(appName) 的任务：\(displayTitle)")
                } else {
                    rowContent
                }
            }
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(FleetTheme.placeholder)
                        .opacity(hovered || clearFocused ? 1 : 0.3)
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }.buttonStyle(.plain).focused($clearFocused)
                    .help("从当前列表清除，不影响原任务")
                    .accessibilityLabel("清除任务：\(displayTitle)")
            }
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .background(hovered && TaskNavigation.canOpen(task) ? FleetTheme.text.opacity(0.055) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        .help("\(appName) · \(displayTitle) · \(TaskNavigation.help(for: task))")
        .alert("无法打开任务", isPresented: $navigationFailed) {
            Button("知道了", role: .cancel) {}
        } message: { Text(navigationMessage) }
    }
    private func openTask() {
        guard !opening else { return }; opening = true
        Task {
            if let message = await navigate(task) {
                navigationMessage = message; navigationFailed = true
            }
            opening = false
        }
    }
    private var rowContent: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                ProviderLogo(provider: task.provider, size: 20).frame(width: 22)
                Text(appName).font(.system(size: 11)).foregroundStyle(FleetTheme.muted)
            }.frame(width: 104, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(displayTitle).font(.system(size: 14, weight: task.state.isActive || task.state.needsAttention || task.state == .unknown ? .semibold : .medium))
                    .foregroundStyle(task.state.isActive || task.state.needsAttention || task.state == .unknown ? FleetTheme.text : FleetTheme.muted)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let activity = task.activity, !activity.isEmpty {
                    Text(activity).font(.system(size: 11)).foregroundStyle(FleetTheme.placeholder).lineLimit(1).help(activity)
                }
                if let tty = task.terminalDisplayName {
                    Text(tty).font(.system(size: 11)).foregroundStyle(FleetTheme.muted)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            TaskStateLabel(state: task.state)
        }
        .foregroundStyle(FleetTheme.text)
        .help("\(appName) · \(displayTitle) · \(task.state == .completed ? "当前轮次已完成" : task.state.label)")
        .accessibilityElement(children: .combine)
    }
}


/// Aligned columns provide room for session names without a card around every record.
struct TaskTile: View {
    let task: AgentTaskRecord
    var onDismiss: () -> Void
    var navigate: @MainActor (AgentTaskRecord) async -> String? = TaskNavigation.open
    @State private var hovered = false
    @FocusState private var clearFocused: Bool
    @State private var navigationFailed = false
    @State private var navigationMessage = ""
    @State private var opening = false
    private var canOpen: Bool { TaskNavigation.canOpen(task) }
    private var displayTitle: String {
        task.source == "claude-hooks" && task.title == "Claude Code 会话" ? "任务名称暂未读取" : task.title
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Group {
                if canOpen {
                    Button(action: openTask) {
                        content.frame(maxWidth: .infinity, minHeight: FleetPanelLayout.taskTileHeight - 12)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(opening).accessibilityLabel("打开任务：\(displayTitle)")
                } else { content }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(FleetTheme.placeholder)
                    .opacity(hovered || clearFocused ? 1 : 0.3)
                    .frame(width: 32, height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain).focused($clearFocused)
                .help("从当前列表清除，不影响原任务")
                .accessibilityLabel("清除任务：\(displayTitle)")
        }
        .padding(.horizontal, 6).padding(.vertical, 6)
        .frame(height: FleetPanelLayout.taskTileHeight)
        .background(hovered && canOpen ? FleetTheme.text.opacity(0.055) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .bottom) { Rectangle().fill(FleetTheme.muted.opacity(0.12)).frame(height: 0.5) }
        .onHover { hovered = $0 }
        .help("\(task.sourceDisplayName) · \(displayTitle)\(task.activity.map { " · " + $0 } ?? "") · \(TaskNavigation.help(for: task))")
        .alert("无法打开任务", isPresented: $navigationFailed) {
            Button("知道了", role: .cancel) {}
        } message: { Text(navigationMessage) }
    }

    private func openTask() {
        guard !opening else { return }; opening = true
        Task {
            if let message = await navigate(task) {
                navigationMessage = message; navigationFailed = true
            }
            opening = false
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                ProviderLogo(provider: task.provider, size: 14).frame(width: 14, height: 14)
                Text(task.terminalDisplayName.map { task.sourceDisplayName + " · " + $0 } ?? task.sourceDisplayName)
                    .font(.system(size: 11)).foregroundStyle(FleetTheme.muted).lineLimit(1)
                Spacer(minLength: 8)
                TaskStateLabel(state: task.state)
            }
            Text(displayTitle)
                .font(.system(size: 14, weight: task.state.isActive || task.state.needsAttention || task.state == .unknown ? .semibold : .medium))
                .foregroundStyle(task.state.isActive || task.state.needsAttention || task.state == .unknown ? FleetTheme.text : FleetTheme.muted)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            // Only render a real excerpt; an empty line in every tile is pure noise.
            if let activity = task.activity, !activity.isEmpty {
                Text(activity).font(.system(size: 11)).foregroundStyle(FleetTheme.placeholder).lineLimit(1)
            }
        }
        .foregroundStyle(FleetTheme.text).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One quiet semantic color carries state; no repeated capsule badges that shout in every tile.
private struct TaskStateLabel: View {
    let state: AgentTaskState
    private var tint: Color { state.needsAttention ? FleetTheme.warning : state.isActive ? FleetTheme.taskActive : FleetTheme.muted }
    var body: some View {
        Text(state.label).font(.system(size: 11, weight: state.needsAttention || state.isActive ? .medium : .regular))
            .foregroundStyle(tint).fixedSize()
    }
}
