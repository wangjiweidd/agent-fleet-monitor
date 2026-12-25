import AppKit
import FleetAdapters
import SwiftUI

@main
struct FleetMonitorApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var scheduler: RefreshScheduler

    init() {
        let settings = AppSettings()
        let scheduler = RefreshScheduler(settings: settings)
        _settings = StateObject(wrappedValue: settings)
        _scheduler = StateObject(wrappedValue: scheduler)
        if CommandLine.arguments.contains("--workflow-preview") ||
            Bundle.main.object(forInfoDictionaryKey: "FleetWorkflowPreview") as? Bool == true {
            DispatchQueue.main.async {
                NSApp.setActivationPolicy(.regular)
                WorkflowPanelController.shared.show()
            }
            return
        }
        DispatchQueue.main.async {
            StatusItemController.shared.configure(scheduler: scheduler, settings: settings)
        }
        TaskMonitor.shared.start()
        if CommandLine.arguments.contains("--show-tasks") {
            DispatchQueue.main.async { TaskPanelController.shared.show() }
        }
        if CommandLine.arguments.contains("--connect-gemini") {
            DispatchQueue.main.async {
                SettingsPanelController.shared.show(scheduler: scheduler, settings: settings)
                Task {
                    _ = await GeminiAdapter.authorizeAccess()
                    await scheduler.refreshAll()
                    scheduler.setAutoRefresh(settings.autoRefreshEnabled)
                }
            }
        } else if CommandLine.arguments.contains("--connect-muse") {
            DispatchQueue.main.async {
                SettingsPanelController.shared.show(scheduler: scheduler, settings: settings)
                Task {
                    _ = await MuseAdapter.authorizeAccess()
                    await scheduler.refreshAll()
                    scheduler.setAutoRefresh(settings.autoRefreshEnabled)
                }
            }
        } else if CommandLine.arguments.contains("--connect-workbuddy") {
            DispatchQueue.main.async {
                SettingsPanelController.shared.show(scheduler: scheduler, settings: settings)
                Task {
                    _ = await WorkBuddyAdapter.authorizeAccess()
                    await scheduler.refreshAll()
                    scheduler.setAutoRefresh(settings.autoRefreshEnabled)
                }
            }
        } else {
            scheduler.setAutoRefresh(settings.autoRefreshEnabled)
        }
        if settings.keepFloating {
            DispatchQueue.main.async {
                FloatingPanelController.shared.setVisible(
                    true, scheduler: scheduler, settings: settings
                )
            }
        }
    }

    var body: some Scene {
        Settings {
            SettingsView()
                .environmentObject(settings)
                .environmentObject(scheduler)
        }.commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") {
                    SettingsPanelController.shared.show(scheduler: scheduler, settings: settings)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .appTermination) {
                Button("退出 AgentFleetMonitor") {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: .command)
            }
        }
    }
}
