import AppKit
import SwiftUI

@main
enum Entry {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--snapshot"), index + 1 < args.count {
            SnapshotRunner.run(output: args[index + 1], arguments: args)
        } else {
            if !args.contains("--demo") { SettingsMigration.runOnce() }
            LanewiseApp.main()
        }
    }
}

struct LanewiseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Lanewise", id: "main") {
            RootView().withAppEnvironment()
        }
        .defaultSize(width: 1240, height: 820)
        .windowToolbarStyle(.unified)
        .commands {
            CommandMenu("Go") {
                ForEach(SidebarItem.allCases) { item in
                    Button(item.title) { Navigation.shared.selection = item }
                        .keyboardShortcut(item.shortcut.map { KeyboardShortcut($0, modifiers: .command) })
                }
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Task { await AppUpdater.shared.checkInteractively() } }
            }
            CommandGroup(replacing: .help) {
                ReleaseNotesCommand()
                Divider()
                Button("Copy Diagnostics") { DiagnosticsReport.copy() }
            }
        }

        Window("Release Notes", id: "release-notes") {
            ReleaseNotesView()
        }
        .defaultSize(width: 520, height: 600)

        Settings {
            SettingsView().withAppEnvironment()
        }

        MenuBarExtra("Lanewise", systemImage: "binoculars") {
            MenuBarContent().withAppEnvironment()
        }
    }
}

private struct ReleaseNotesCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Lanewise Release Notes") { openWindow(id: "release-notes") }
    }
}

extension View {
    @MainActor
    func withAppEnvironment() -> some View {
        environment(GameMonitor.shared)
            .environment(AppSettings.shared)
            .environment(OverlayManager.shared)
            .environment(MetaStore.shared)
            .environment(Navigation.shared)
            .environment(MatchHistoryStore.shared)
            .environment(PlayerLookupStore.shared)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare binary (`swift run`) rather than an .app bundle.
        NSApp.setActivationPolicy(.regular)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
        let monitor = GameMonitor.shared
        monitor.onPhaseChange = { phase in
            OverlayManager.shared.handlePhase(phase)
            // Between games is a good moment to look for a newer Lanewise (once a day at most). Only with the client
            // connected: a connection that drops mid-game also reads as "no game" for a moment.
            if !phase.isInGame, monitor.status == .connected { Task { await AppUpdater.shared.checkIfDue() } }
        }
        HotKeys.registerDefaults()
        LoginItem.enableByDefaultOnce()
        // Cached OP.GG answers are only good for 6 hours; clear out the ones nobody asked for in a week.
        Task.detached(priority: .background) { DiskCache.prune(olderThan: DiskCache.keptFor) }
        if AppSettings.shared.notifyMatchFound || AppSettings.shared.notifyPostGame {
            Notifier.requestAuthorization()
        }
        if CommandLine.arguments.contains("--demo") {
            Task { @MainActor in
                await DataDragon.shared.load()
                monitor.enterDemo()
            }
        } else {
            monitor.start()
            // Once things have settled after launch (Lanewise opens at login, sometimes before the network is up).
            Task {
                try? await Task.sleep(for: .seconds(30))
                await AppUpdater.shared.checkIfDue()
            }
        }
    }

    /// Closing the window keeps the app (and its overlay panels) running from the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct MenuBarContent: View {
    @Environment(GameMonitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(OverlayManager.self) private var overlay
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var settings = settings
        SessionSummaryMenuSection()
        Text(monitor.statusText)
        Text(monitor.phase.label)
        Divider()
        Button("Open Lanewise") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Toggle("Overlay", isOn: $settings.overlayEnabled)
            .keyboardShortcut(settings.binding(.overlay).keyboardShortcut)
        Button(overlay.isMoveMode ? "Done Arranging" : "Arrange Panels") { overlay.isMoveMode.toggle() }
            .keyboardShortcut(settings.binding(.arrange).keyboardShortcut)
        Divider()
        Menu("Preview") {
            Button("Draft") { monitor.enterDemo(.champSelect) }
            Button("Loading Screen") { monitor.enterDemo(.loadingScreen) }
            Button("In Game") { monitor.enterDemo(.inGame) }
            Button("ARAM Mayhem") { monitor.enterDemo(.inGame, mode: .aramMayhem) }
            if monitor.status == .demo {
                Button("End Preview") { monitor.exitDemo() }
            }
        }
        Button(AppUpdater.shared.update.map { "Update to Lanewise \($0.version)…" } ?? "Check for Updates…") {
            Task { await AppUpdater.shared.checkInteractively() }
        }
        Button("Copy Diagnostics") { DiagnosticsReport.copy() }
        SettingsLink { Text("Settings…") }
            .keyboardShortcut(",", modifiers: .command)
        Divider()
        Button("Quit Lanewise") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
