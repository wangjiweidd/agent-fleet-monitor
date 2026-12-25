import AppKit
import FleetOrchestration
import SwiftUI

@MainActor
final class WorkflowPanelController {
    static let shared = WorkflowPanelController()
    private var panel: NSPanel?

    func show() {
        if panel == nil {
            let window = NSPanel(contentRect: NSRect(x: 180, y: 170, width: 670, height: 640),
                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "任务编排"
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.contentMinSize = NSSize(width: 550, height: 450)
            window.contentView = NSHostingView(rootView: WorkflowPanel())
            panel = window
        }
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@MainActor
private struct WorkflowPanel: View {
    @State private var workspace: URL?
    @State private var codexPrompt = ""
    @State private var antigravityPrompt = ""
    @State private var includeSummary = true
    @State private var session = WorkflowPanelSession()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("并行派发").font(.title2.weight(.semibold))
                Text("启动新的只读任务。任务进度由两边共享，结果可交由 Codex 汇总。")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("选择项目目录…", action: chooseDirectory).disabled(session.isRunning)
                    Text(workspace?.path ?? "请选择项目目录")
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .help(workspace?.path ?? "")
                }
                promptField("Codex", text: $codexPrompt)
                promptField("Antigravity", text: $antigravityPrompt)
                Toggle("两项任务都完成后，由 Codex 汇总", isOn: $includeSummary)
                    .disabled(session.isRunning)
                HStack {
                    Button("启动工作流", action: start)
                        .buttonStyle(.borderedProminent)
                        .disabled(workspace == nil || codexPrompt.isBlank || antigravityPrompt.isBlank || session.isRunning)
                    if session.isRunning {
                        Button("请求停止") { session.cancel() }.disabled(session.isCancelling)
                    }
                    Spacer()
                    if let file = session.file {
                        Button("在 Finder 中查看进度文件") {
                            NSWorkspace.shared.activateFileViewerSelecting([file])
                        }
                    }
                }
                if let message = session.message {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
                if let tasks = session.snapshot?.tasks {
                    Divider()
                    ForEach(tasks, id: \.id) { task in
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(title(for: task)) · \(label(for: task.phase))").font(.headline)
                            if let activity = task.activity {
                                Text(activity).font(.caption).foregroundStyle(.secondary)
                            }
                            if let output = task.output {
                                Text(output).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func promptField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            TextField("输入只读子任务", text: text, axis: .vertical)
                .lineLimit(3...6).textFieldStyle(.roundedBorder)
                .accessibilityLabel(title + "子任务")
                .disabled(session.isRunning)
        }
    }

    private func chooseDirectory() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.prompt = "选择"
        if picker.runModal() == .OK { workspace = picker.url }
    }

    private func start() {
        guard let workspace else { return }
        var tasks = [
            WorkItem(id: "codex", executor: .codex, prompt: codexPrompt),
            WorkItem(id: "antigravity", executor: .antigravity, prompt: antigravityPrompt),
        ]
        if includeSummary {
            tasks.append(WorkItem(id: "summary", executor: .codex,
                prompt: "汇总两项前置任务的结果，列出结论、支持证据和待确认事项。",
                dependencies: ["codex", "antigravity"]))
        }
        session.start(Workflow(workspace: workspace.path, tasks: tasks))
    }

    private func title(for task: WorkProgress) -> String {
        if task.id == "summary" { return "Codex 汇总" }
        return task.executor == .codex ? "Codex" : "Antigravity"
    }

    private func label(for phase: WorkPhase) -> String {
        switch phase {
        case .queued: return "排队"
        case .running: return "运行中"
        case .succeeded: return "已完成"
        case .failed: return "失败"
        case .blocked: return "受前置任务阻塞"
        case .cancelled: return "已停止"
        case .timedOut: return "超时"
        case .unknown: return "结果待核实"
        }
    }
}

@Observable @MainActor
private final class WorkflowPanelSession {
    private(set) var file: URL?
    private(set) var snapshot: WorkflowProgress?
    private(set) var message: String?
    private(set) var isCancelling = false
    private var cancellation: WorkflowCancellation?
    var isRunning: Bool { cancellation != nil }

    func start(_ workflow: Workflow) {
        guard !isRunning else { return }
        let stop = WorkflowCancellation()
        cancellation = stop
        isCancelling = false
        file = nil
        snapshot = nil
        message = nil

        let refresh = Task {
            while !Task.isCancelled {
                updateSnapshot()
                try? await Task.sleep(for: .milliseconds(350))
            }
        }
        Task {
            defer {
                refresh.cancel()
                updateSnapshot()
                cancellation = nil
                isCancelling = false
            }
            do {
                _ = try await WorkflowRunner().run(workflow, stateDirectory: WorkflowRunner.defaultStateDirectory,
                    cancellation: stop, onStart: { [weak self] file in
                        await self?.attach(to: file)
                    })
                message = "工作流已完成。"
            } catch {
                message = isCancelling ? "已处理停止请求，请查看各任务结果。" : error.localizedDescription
            }
        }
    }

    func cancel() {
        isCancelling = true
        cancellation?.request()
    }

    private func attach(to file: URL) {
        self.file = file
        updateSnapshot()
    }

    private func updateSnapshot() {
        guard let file, let snapshot = try? WorkflowProgress.read(from: file) else { return }
        self.snapshot = snapshot
    }
}

private extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
