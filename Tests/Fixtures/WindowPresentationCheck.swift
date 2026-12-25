import AppKit
import SwiftUI

// Fixture dependencies: the real window controllers run without accessing any account or UserDefaults.
@MainActor final class AppSettings: ObservableObject {
    @Published var keepFloating = false
    @Published var showMiniText = false
}
@MainActor final class RefreshScheduler: ObservableObject {}
struct MenuBarLabel: View {
    @EnvironmentObject var settings: AppSettings
    var onSummaryChange: (String) -> Void = { _ in }
    var body: some View { Text(settings.showMiniText ? "Fleet 5,011.34" : "F").font(.system(size: 12)) }
}
struct MenuBarView: View {
    var onContentSizeChange: ((CGSize) -> Void)? = nil
    var body: some View {
        Text("额度窗口测试").frame(width: 560, height: 100)
            .onAppear { onContentSizeChange?(CGSize(width: 560, height: 100)) }
    }
}
struct SettingsView: View {
    var body: some View { Text("设置窗口测试").frame(width: 400, height: 120) }
}

@main struct Check {
    @MainActor static var fixtureClick: NSEvent?
    @MainActor static func pump() {
        let end = Date().addingTimeInterval(0.16)
        while Date() < end { RunLoop.main.run(mode: .default, before: end) }
    }
    @MainActor static func toggle() {
        statusButton().performClick(nil)
        pump()
    }
    @MainActor static func statusButton() -> NSStatusBarButton {
        func find(_ view: NSView) -> NSStatusBarButton? {
            if let button = view as? NSStatusBarButton, button.target === StatusItemController.shared { return button }
            return view.subviews.lazy.compactMap { find($0) }.first
        }
        return NSApp.windows.lazy.compactMap { $0.contentView.flatMap { find($0) } }.first!
    }
    @MainActor static func settingsWindow() -> NSWindow {
        let windows = NSApp.windows.filter { $0.title == "设置" }
        precondition(windows.count == 1, "Settings must reuse one window")
        return windows[0]
    }
    @MainActor static func popoverWindow() -> NSWindow {
        func containsQuotaView(_ view: NSView) -> Bool {
            String(describing: type(of: view)).contains("MenuBarView") || view.subviews.contains(where: containsQuotaView)
        }
        return NSApp.windows.first { $0.isVisible && $0.contentView.map(containsQuotaView) == true }!
    }
    @MainActor static func click(in window: NSWindow, at point: NSPoint = NSPoint(x: 12, y: 12)) {
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        fixtureClick = event
        defer { fixtureClick = nil }
        NSApp.postEvent(event, atStart: true)
        if let queued = NSApp.nextEvent(matching: .leftMouseDown, until: Date().addingTimeInterval(0.3),
                                        inMode: .default, dequeue: true) {
            NSApp.sendEvent(queued)
        }
        pump()
    }
    @MainActor static func checks() {
        // Correct synthetic queue coordinates before the production outside-click monitor runs.
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { queued in
            guard let event = fixtureClick, queued.windowNumber == event.windowNumber,
                  queued.eventNumber == event.eventNumber else { return queued }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        let scheduler = RefreshScheduler(), settings = AppSettings()
        StatusItemController.shared.configure(scheduler: scheduler, settings: settings)
        pump()
        let button = statusButton(), width = button.bounds.width
        settings.showMiniText = true
        pump()
        precondition(button.bounds.width > width, "Status text must resize the menu bar item")
        let center = NSPoint(x: button.bounds.midX, y: button.bounds.midY)
        precondition(button.hitTest(button.convert(center, to: button.superview)) === button, "The label must not swallow button clicks")
        print("PASS status label sizing and complete button hit area")
        let outside = NSPanel(contentRect: NSRect(x: 80, y: 80, width: 220, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        outside.isReleasedWhenClosed = false
        outside.title = "Outside-click fixture"
        outside.orderFront(nil)
        toggle()
        let popupWindow = popoverWindow()
        click(in: popupWindow)
        precondition(StatusItemController.shared.isPresented, "Clicks inside must keep the popover open")
        click(in: outside)
        precondition(!StatusItemController.shared.isPresented, "Clicks elsewhere in this app must dismiss the popover")
        toggle()
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        pump()
        precondition(!StatusItemController.shared.isPresented, "Switching away must dismiss the popover")
        outside.close()
        print("PASS inside clicks, outside clicks and app deactivation dismissal")
        for _ in 0..<3 {
            toggle()
            precondition(StatusItemController.shared.isPresented)
            SettingsPanelController.shared.show(scheduler: scheduler, settings: settings)
            pump()
            precondition(!StatusItemController.shared.isPresented)
            precondition(settingsWindow().isVisible)
            NSApp.activate(ignoringOtherApps: true)
            pump()
            precondition(!StatusItemController.shared.isPresented, "Activation must not revive the quota popover")
            SettingsPanelController.shared.show(scheduler: scheduler, settings: settings)
            precondition(settingsWindow().isVisible)
            settingsWindow().performClose(nil)
            pump()
            precondition(!StatusItemController.shared.isPresented)
        }
        print("PASS repeated Settings opens, activation, popover dismissal and reopening")

        settings.keepFloating = true
        FloatingPanelController.shared.setVisible(true, scheduler: scheduler, settings: settings)
        pump()
        let floating = NSApp.windows.first { $0.title == "额度监控" }!
        precondition(floating.isVisible)
        SettingsPanelController.shared.show(scheduler: scheduler, settings: settings, sourceWindow: floating)
        pump()
        precondition(!floating.isVisible && settingsWindow().isVisible)
        NSApp.activate(ignoringOtherApps: true)
        pump()
        precondition(!floating.isVisible)
        settingsWindow().performClose(nil)
        pump()
        precondition(floating.isVisible)
        // A real close-button action must turn the persisted visibility preference off.
        floating.standardWindowButton(.closeButton)!.performClick(nil)
        pump()
        precondition(!floating.isVisible && !settings.keepFloating)
        SettingsPanelController.shared.show(scheduler: scheduler, settings: settings)
        settingsWindow().performClose(nil)
        pump()
        precondition(!floating.isVisible)
        print("PASS floating panel suspension, preference-aware restore and close button")

        SettingsPanelController.shared.show(scheduler: scheduler, settings: settings)
        settings.keepFloating = true
        FloatingPanelController.shared.setVisible(true, scheduler: scheduler, settings: settings)
        precondition(!floating.isVisible)
        settings.keepFloating = false
        FloatingPanelController.shared.setVisible(false, scheduler: scheduler, settings: settings)
        settingsWindow().performClose(nil)
        pump()
        precondition(!floating.isVisible)
        toggle()
        precondition(StatusItemController.shared.isPresented)
        StatusItemController.shared.dismiss()
        pump()
        precondition(!StatusItemController.shared.isPresented)
        print("PASS preference changes during Settings and explicit quota close")
        NSApp.stop(nil)
    }
    @MainActor static func main() {
        setbuf(stdout, nil)
        let app = NSApplication.shared
        // These are native windows in an isolated test process, not the installed monitor or source agents.
        app.setActivationPolicy(.accessory)
        DispatchQueue.main.async { checks() }
        app.run()
    }
}
