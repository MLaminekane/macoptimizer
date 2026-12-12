import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if DebugTools.handle() { exit(0) }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if !FS.hasFullDiskAccess { FS.registerForFullDiskAccess() }
        // In the background, give cached-but-free memory back to macOS.
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                               object: nil, queue: .main) { _ in Memory.relief() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { SettingsVM.offerTouchIDIfNeeded() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct MacOptimizerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var monitor = SystemMonitor.shared
    @StateObject private var activity = ActivityLog.shared

    init() {
        // Launched by the background agent: do the hourly check, never show UI.
        if CommandLine.arguments.contains("--agent") {
            AutoClean.runAgent()
            exit(0)
        }
    }

    var body: some Scene {
        Window("MacOptimizer", id: "main") {
            RootView()
                .environmentObject(monitor)
                .environmentObject(activity)
                .frame(minWidth: 1120, minHeight: 720)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1240, height: 780)

        Settings {
            SettingsView()
        }

        MenuBarExtra {
            MenuBarMonitorView()
                .environmentObject(monitor)
                .environmentObject(activity)
        } label: {
            Image(systemName: "sparkles")
        }
        .menuBarExtraStyle(.window)
    }
}
