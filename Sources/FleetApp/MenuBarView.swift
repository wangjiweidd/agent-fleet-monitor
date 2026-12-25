import AppKit
import FleetCore
import SwiftUI

/// 点击菜单栏图标展开的内容；悬浮窗复用同一个视图。
struct MenuBarView: View {
    @EnvironmentObject private var scheduler: RefreshScheduler
    @EnvironmentObject private var settings: AppSettings

    var onContentSizeChange: ((CGSize) -> Void)? = nil
    @State var tasksExpanded = false

    private let order: [Provider] = [.codex, .gemini, .antigravity, .muse, .grokBot, .workBuddy, .qwenWork]
    private let windowReference = FleetWindowReference()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                FleetBrandLogo(size: 28)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                Text("Agent Fleet").font(.system(size: 18, weight: .semibold))
                Spacer()
                refreshControls
                Menu {
                    Toggle(isOn: Binding(
                        get: { settings.autoRefreshEnabled },
                        set: { enabled in
                            settings.autoRefreshEnabled = enabled
                            scheduler.setAutoRefresh(enabled)
                        }
                    )) {
                        Label("自动刷新", systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button("任务编排…", systemImage: "point.3.connected.trianglepath.dotted") { WorkflowPanelController.shared.show() }
                    Button("任务历史…", systemImage: "clock") { TaskPanelController.shared.show() }
                    Button("设置…", systemImage: "gearshape") {
                        SettingsPanelController.shared.show(scheduler: scheduler, settings: settings, sourceWindow: windowReference.window)
                    }
                    Divider()
                    Button("退出 Agent Fleet", systemImage: "power") {
                        NSApplication.shared.terminate(nil)
                    }
                } label: {
                    HeaderActionSymbol(isMore: true)
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .modifier(FleetControlMaterial())
                .help("更多：自动刷新、设置与退出")
                .accessibilityLabel("更多操作")

            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            VStack(alignment: .leading, spacing: 10) {
                QuotaCardRow(spacing: 10, weights: [1, 1, 2]) {
                    ForEach(order.prefix(3), id: \.self) { provider in
                        QuotaCardView(provider: provider, snapshot: scheduler.snapshots[provider])
                    }
                }
                QuotaCardRow(spacing: 10) {
                    ForEach(order.dropFirst(3), id: \.self) { provider in
                        QuotaCardView(provider: provider, snapshot: scheduler.snapshots[provider])
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            InlineTaskSummary(monitor: .shared, expanded: $tasksExpanded)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

        }
        .background(FleetWindowReader(reference: windowReference))
        .frame(width: FleetPanelLayout.width)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(FleetTheme.text)
        .background { FleetGlassPanel() }
        .background {
            GeometryReader { geometry in
                Color.clear.onChange(of: geometry.size, initial: true) { _, size in
                    onContentSizeChange?(size)
                }
            }
        }
        .task { await scheduler.refreshDailyCredits() }

    }

    private var refreshControls: some View {
        HStack(spacing: 8) {
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
                Text(scheduler.isRefreshing ? "正在刷新…" : summary(at: timeline.date))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(FleetTheme.muted)
                    .lineLimit(1)
            }
            .help(settings.autoRefreshEnabled ? "自动刷新已开启；显示最早的成功采样时间" : "自动刷新已关闭")
            RefreshButton(isLoading: scheduler.isRefreshing) {
                Task { await scheduler.refreshAll() }
            }
            .disabled(scheduler.isRefreshing)
            .frame(width: 30, height: 30)
            .modifier(FleetControlMaterial())
        }
    }

    private func summary(at now: Date) -> String {
        let snapshots = order.compactMap { scheduler.snapshots[$0] }
        let incomplete = order.count - snapshots.filter { $0.status == .ok }.count
        if snapshots.isEmpty { return "等待首次刷新…" }
        if incomplete > 0 { return "\(incomplete) 个未更新" }
        // The oldest successful timestamp avoids presenting an older provider as freshly updated.
        guard let oldest = snapshots.map(\.fetchedAt).min() else { return "等待首次刷新…" }
        return Format.ago(from: oldest, relativeTo: now)
    }

}

private struct RefreshButton: View {
    var isLoading = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                if isLoading {
                    ProgressView().controlSize(.mini).accessibilityHidden(true)
                } else {
                    HeaderActionSymbol(isMore: false)
                }
            }.foregroundStyle(FleetTheme.text).frame(width: 24, height: 24)
                // Plain buttons only hit-test drawn pixels; the hollow ring left the centre unclickable.
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(isLoading ? "正在刷新…" : "立即刷新")
        .accessibilityLabel(isLoading ? "正在刷新" : "立即刷新")
    }
}

/// Native symbols share one scale while their surrounding controls keep a full click target.
private struct HeaderActionSymbol: View {
    let isMore: Bool
    var body: some View {
        Image(systemName: isMore ? "ellipsis" : "arrow.clockwise")
            .font(.system(size: 14, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(FleetTheme.text)
            .frame(width: 18, height: 18)
    }
}

/// Glass belongs to the operation layer; numeric cards retain an opaque reading surface.
private struct FleetControlMaterial: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(FleetTheme.card, in: Capsule())
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: .capsule)
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }
}

/// Capture this view's actual window; never hide an unrelated application window.
@MainActor
private final class FleetWindowReference {
    weak var window: NSWindow?
}
private struct FleetWindowReader: NSViewRepresentable {
    let reference: FleetWindowReference
    func makeNSView(context: Context) -> WindowView {
        let view = WindowView(); view.reference = reference; return view
    }
    func updateNSView(_ nsView: WindowView, context: Context) {
        nsView.reference = reference
        reference.window = nsView.window
    }
    final class WindowView: NSView {
        var reference: FleetWindowReference?
        // This observer spans the panel but must never consume its controls' mouse events.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reference?.window = window
        }
    }
}
