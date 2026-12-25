import AppKit
import SwiftUI

/// Settings owns one panel; opening it ends the quota popover's presentation before activation.
@MainActor
final class SettingsPanelController: NSObject, NSWindowDelegate {
    static let shared = SettingsPanelController()
    private var panel: NSPanel?
    private weak var scheduler: RefreshScheduler?
    private weak var settings: AppSettings?
    private override init() { super.init() }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === panel,
              let scheduler, let settings else { return }
        FloatingPanelController.shared.resumeAfterSettings(scheduler: scheduler, settings: settings)
    }

    func show(scheduler: RefreshScheduler, settings: AppSettings, sourceWindow: NSWindow? = nil) {
        self.scheduler = scheduler
        self.settings = settings
        StatusItemController.shared.dismiss()
        FloatingPanelController.shared.suspendForSettings()
        if sourceWindow !== panel { sourceWindow?.orderOut(nil) }
        if panel == nil {
            let content = SettingsView()
                .environmentObject(scheduler)
                .environmentObject(settings)
                .frame(width: 400)
            let hosting = NSHostingView(rootView: content)
            let newPanel = NSPanel(
                contentRect: NSRect(x: 200, y: 200, width: 424, height: 620),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            newPanel.delegate = self
            newPanel.isReleasedWhenClosed = false
            newPanel.hidesOnDeactivate = false
            newPanel.title = "设置"
            newPanel.contentView = hosting
            panel = newPanel
        }
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }
}
