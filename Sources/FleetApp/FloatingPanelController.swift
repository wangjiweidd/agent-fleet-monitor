import AppKit
import SwiftUI

/// "保持悬浮"小窗：NSPanel 常置顶，所有 Space 可见，复用 MenuBarView。
@MainActor
final class FloatingPanelController: NSObject, NSWindowDelegate {
    static let shared = FloatingPanelController()
    private var panel: NSPanel?
    private weak var settings: AppSettings?
    private var settingsPresented = false
    private var restoreAfterSettings = false
    private override init() { super.init() }

    func suspendForSettings() {
        if !settingsPresented { restoreAfterSettings = panel?.isVisible == true }
        settingsPresented = true
        panel?.orderOut(nil)
    }

    func resumeAfterSettings(scheduler: RefreshScheduler, settings: AppSettings) {
        settingsPresented = false
        let restore = restoreAfterSettings && settings.keepFloating
        restoreAfterSettings = false
        if restore { show(scheduler: scheduler, settings: settings) }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === panel else { return }
        settings?.keepFloating = false
        restoreAfterSettings = false
    }

    func setVisible(_ visible: Bool, scheduler: RefreshScheduler, settings: AppSettings) {
        self.settings = settings
        if settingsPresented {
            restoreAfterSettings = visible
            panel?.orderOut(nil)
            return
        }
        if visible {
            show(scheduler: scheduler, settings: settings)
        } else {
            restoreAfterSettings = false
            panel?.orderOut(nil)
        }
    }

    private func show(scheduler: RefreshScheduler, settings: AppSettings) {
        if panel == nil {
            let newPanel = NSPanel(
                contentRect: NSRect(x: 120, y: 120, width: FleetPanelLayout.width, height: 500),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            let content = MenuBarView(onContentSizeChange: { [weak newPanel] size in
                guard let newPanel, size.width > 0, size.height > 0 else { return }
                let top = newPanel.frame.maxY
                newPanel.setContentSize(size)
                newPanel.setFrameOrigin(NSPoint(x: newPanel.frame.minX, y: top - newPanel.frame.height))
            })
                .environmentObject(scheduler)
                .environmentObject(settings)
                .frame(width: FleetPanelLayout.width)
            let hosting = NSHostingView(rootView: content)
            newPanel.delegate = self
            newPanel.isReleasedWhenClosed = false
            newPanel.hidesOnDeactivate = false
            newPanel.isOpaque = false
            newPanel.backgroundColor = .clear
            newPanel.titlebarAppearsTransparent = true
            newPanel.isFloatingPanel = true
            newPanel.level = .floating
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            newPanel.title = "额度监控"
            newPanel.contentView = hosting
            panel = newPanel
        }
        panel?.makeKeyAndOrderFront(nil)
    }
}
