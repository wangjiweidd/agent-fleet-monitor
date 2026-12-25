import AppKit
import FleetCore
import SwiftUI

@main struct TaskNavigationClickCheck {
    @MainActor static func main() {
        _ = NSApplication.shared
        let task = AgentTaskRecord(id: "cay:11111111-2222-4333-8444-555555555555", provider: .codex,
            title: "示例任务", projectPath: "", state: .running, updatedAt: Date(), source: "codex-cay-local-turns")
        var opened = 0, dismissed = 0
        let navigate: @MainActor (AgentTaskRecord) async -> String? = { selected in
            precondition(selected.id == task.id); opened += 1; return nil
        }
        for row in [false, true] {
            let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 500, height: 80),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view: AnyView = row
                ? AnyView(TaskListRow(task: task, onDismiss: { dismissed += 1 }, navigate: navigate))
                : AnyView(TaskTile(task: task, onDismiss: { dismissed += 1 }, navigate: navigate))
            window.contentView = NSHostingView(rootView: view.frame(width: 500, height: 80))
            window.orderFront(nil); pump()
            let previous = opened
            click(window, at: NSPoint(x: 250, y: 40))
            precondition(opened == previous + 1 && dismissed == (row ? 1 : 0), "Task body must navigate without dismissing")
            click(window, at: NSPoint(x: row ? 488 : 482, y: 40))
            precondition(opened == previous + 1 && dismissed == (row ? 2 : 1), "Dismiss button must not navigate")
            window.close()
        }
        print("PASS native task tile and history-row clicks; dismiss remains independent")
    }
    @MainActor static func pump() { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
    @MainActor static func click(_ window: NSWindow, at point: NSPoint) {
        let events = [NSEvent.EventType.leftMouseDown, .leftMouseUp].map {
            NSEvent.mouseEvent(with: $0, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { event in
            event.windowNumber == window.windowNumber && event.eventNumber == 1 ? events[1] : event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        NSApp.postEvent(events[1], atStart: true); NSApp.sendEvent(events[0])
        if let event = NSApp.nextEvent(matching: .leftMouseUp, until: Date().addingTimeInterval(0.3), inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
        pump()
    }
}
