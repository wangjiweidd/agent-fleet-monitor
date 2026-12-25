import AppKit
import SwiftUI

/// Own the popover's presentation state so opening Settings closes it, rather than only hiding its window.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    static let shared = StatusItemController()
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var outsideClickMonitor: Any?
    private var localClickMonitor: Any?
    private var deactivateObserver: NSObjectProtocol?
    var isPresented: Bool { popover.isShown }

    func configure(scheduler: RefreshScheduler, settings: AppSettings) {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(togglePopover)
        button.toolTip = "Agent Fleet"
        button.setAccessibilityLabel("Agent Fleet，额度与当前任务")

        let contentLabel = MenuBarLabel(onSummaryChange: { [weak button] summary in
            button?.toolTip = summary
            button?.setAccessibilityLabel(summary)
        })
            .environmentObject(scheduler).environmentObject(settings)
            .fixedSize()
            .background {
                GeometryReader { geometry in
                    Color.clear.onChange(of: geometry.size, initial: true) { [weak self] _, size in
                        self?.statusItem?.length = max(28, ceil(size.width) + 12)
                    }
                }
            }
        let host = StatusLabelHost(rootView: contentLabel)
        host.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(host)
        NSLayoutConstraint.activate([
            host.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            host.centerYAnchor.constraint(equalTo: button.centerYAnchor)
        ])
        item.length = max(28, ceil(host.fittingSize.width) + 12)

        popover.behavior = .transient
        popover.delegate = self
        popover.animates = false
        let content = MenuBarView(onContentSizeChange: { [weak self] size in
            guard size.width > 0, size.height > 0 else { return }
            self?.popover.contentSize = size
        }).environmentObject(scheduler).environmentObject(settings)
        popover.contentViewController = NSHostingController(rootView: content)
        popover.contentSize = NSSize(width: FleetPanelLayout.width, height: 620)
    }

    func dismiss() {
        stopDismissalMonitoring()
        // performClose resets NSPopover.isShown and its event tracking, unlike NSWindow.orderOut.
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        stopDismissalMonitoring()
    }

    private func startDismissalMonitoring() {
        stopDismissalMonitoring()
        // Accessory apps do not always receive AppKit's transient-popover dismissal.
        // Mouse monitors require no keyboard monitoring or Accessibility permission.
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            Task { @MainActor in self?.dismiss() }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            self?.dismissIfOutside(event)
            return event // The clicked app/control still receives its original click.
        }
        deactivateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: NSApp, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.dismiss() }
        }
    }

    private func dismissIfOutside(_ event: NSEvent) {
        guard popover.isShown else { return }
        let window = event.window
        // Allow the More menu and other menus belonging to popover controls to finish tracking.
        if let window, window.level.rawValue >= NSWindow.Level.popUpMenu.rawValue { return }
        let point = window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
        if let frame = popover.contentViewController?.view.window?.frame, frame.contains(point) { return }
        if let button = statusItem?.button, let barWindow = button.window,
           barWindow.convertToScreen(button.convert(button.bounds, to: nil)).contains(point) { return }
        dismiss()
    }

    private func stopDismissalMonitoring() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        if let deactivateObserver { NotificationCenter.default.removeObserver(deactivateObserver) }
        outsideClickMonitor = nil
        localClickMonitor = nil
        deactivateObserver = nil
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            dismiss()
        } else {
            // SwiftUI controls (including the More menu) need our app to own keyboard/menu focus.
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            startDismissalMonitoring()
        }
    }

}

/// Let the underlying NSStatusBarButton receive clicks anywhere on the rendered label.
private final class StatusLabelHost<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
