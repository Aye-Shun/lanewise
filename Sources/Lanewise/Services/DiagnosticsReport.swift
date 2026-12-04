import AppKit
import Carbon.HIToolbox
import Foundation

/// A plain-text picture of what Lanewise sees, for working out a problem that only shows on one Mac or in one window
/// mode (the HUD over a full-screen game, say). It goes to the clipboard when asked for (Help → Copy Diagnostics) and
/// nowhere else. It has versions, settings, screens, windows and states in it, the name of the app in front, and the
/// last steps Lanewise took with the League client (`ActivityLog`: counts and outcomes); it has no Riot ID, no player
/// names and nothing about how your games went.
@MainActor
enum DiagnosticsReport {
    /// The picture as it was during the last game: a report asked for afterwards can no longer see the game's window
    /// or the tiles over it.
    private(set) static var lastInGame: (text: String, takenAt: Date, reason: String)?

    /// Everything, as text: the state now, then the state kept from the last game if there is one.
    static func text(now: Date = Date()) -> String {
        var lines = ["Lanewise diagnostics, \(stamp(now))", ""]
        lines += section(now: now)
        if let kept = lastInGame {
            lines += ["", "--- During the last game (\(kept.reason), \(stamp(kept.takenAt))) ---", kept.text]
        } else {
            lines += ["", "--- No game since Lanewise was opened: play one (or open a preview) and copy this again. ---"]
        }
        lines += ["", activity(ActivityLog.shared.all)]
        return lines.joined(separator: "\n")
    }

    /// What Lanewise last did with the League client: phases, how the players of a game loaded, each rune import's
    /// steps. Oldest first; kept on this Mac across restarts.
    static func activity(_ entries: [String]) -> String {
        guard !entries.isEmpty else { return "--- Recent activity: none recorded yet (it fills in as you play) ---" }
        return (["--- Recent activity (last \(entries.count) lines, oldest first) ---"] + entries).joined(separator: "\n")
    }

    /// Puts the report on the clipboard.
    static func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text(), forType: .string)
    }

    /// Keeps the picture of this moment as the last game's. The overlay asks for it a little after a game goes live and
    /// when Tab is first held, the two moments worth seeing afterwards.
    static func captureInGame(reason: String) {
        lastInGame = (section(now: Date()).joined(separator: "\n"), Date(), reason)
    }

    // MARK: - The picture

    private static func section(now: Date) -> [String] {
        let monitor = GameMonitor.shared
        let overlay = OverlayManager.shared
        let settings = AppSettings.shared
        var lines: [String] = []

        // The app and the Mac.
        let bundle = Bundle.main.bundleURL
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info["CFBundleVersion"] as? String ?? "-"
        lines.append("App: \(version) (\(build)) at \(tilde(bundle.path)); app bundle: \(yes(bundle.pathExtension == "app")); moved aside by macOS: \(yes(bundle.path.contains("/AppTranslocation/")))")
        lines.append("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString), \(architecture)")

        // Screens.
        let screens = NSScreen.screens
        lines.append("Screens: \(screens.count)")
        for (index, screen) in screens.enumerated() {
            lines.append("  #\(index + 1): \(rect(screen.frame)) at \(Int(screen.backingScaleFactor))x\(screen == NSScreen.main ? " [main]" : "")")
        }

        // League.
        let mode = monitor.gameMode
        lines.append("League: \(status(monitor.status)), phase \(monitor.phase.label), mode \(mode.rawValue) (queue \(number(monitor.queueId)), map \(number(monitor.mapId)))")
        let front = NSWorkspace.shared.frontmostApplication
        lines.append("App in front: \(front?.localizedName ?? "none") (\(front?.bundleIdentifier ?? "no id")); counts as League: \(yes(GameWindow.isFrontmost))")
        let leagueWindows = Self.leagueWindows()
        lines.append("League windows on screen: \(leagueWindows.count)")
        for window in leagueWindows {
            let covers = screens.contains { abs($0.frame.width - window.bounds.width) < 2 && abs($0.frame.height - window.bounds.height) < 2 }
            lines.append("  \(window.owner): \(rect(window.bounds)), level \(window.layer), covers a whole screen: \(yes(covers))")
        }
        if let live = monitor.live {
            let active = live.activePlayer
            lines.append("Live game data: yes, clock \(Format.clock(live.gameData?.gameTime ?? 0)), \(live.allPlayers.count) players, my level \(number(active?.level)), skill points reported: \(yes(active?.abilityLevels != nil)), my player found: \(yes(monitor.activeLivePlayer != nil))")
        } else {
            lines.append("Live game data: no")
        }

        // The overlay.
        lines.append("Overlay: \(onOff(settings.overlayEnabled)); hide when League isn't in front: \(onOff(settings.onlyOverGame)); keep everything on screen: \(onOff(settings.showAlways)); arranging: \(yes(overlay.isMoveMode))")
        lines.append("Tiles turned on: \(names(settings.enabledPanels)); wanted now: \(names(overlay.desiredPanels())); shown now: \(names(overlay.visiblePanels))")
        lines.append("Tab: held \(yes(overlay.tabHeld)), key down right now \(yes(KeyState.isDown(kVK_Tab))); Input Monitoring: \(KeyState.hasInputMonitoring ? "granted" : "not granted (only the shop key needs it)")")
        let screenFrames = screens.map(\.frame)
        for kind in OverlayWindowKind.allCases {
            guard let window = overlay.window(ifCreated: kind) else {
                lines.append("  \(kind.title) window: not created")
                continue
            }
            let onScreen = screenFrames.contains { $0.contains(window.frame) }
            lines.append("  \(kind.title) window: \(rect(window.frame)), level \(window.level.rawValue) (the shield over a taken display is \(Int(CGShieldingWindowLevel()))), "
                + "visible \(yes(window.isVisible)), on the active Space \(yes(window.isOnActiveSpace)), covered \(yes(!window.occlusionState.contains(.visible))), "
                + "opacity \(String(format: "%.2f", window.alphaValue)), wholly on a screen \(yes(onScreen)), follows the HUD \(yes(window.parent != nil))")
        }
        let shortcuts = HotkeyAction.allCases.map { "\($0.rawValue) \(settings.binding($0).label)" }.joined(separator: ", ")
        let always = HotkeyAction.allCases.filter { HotKeys.shared.alwaysRegistered.contains($0) }.map(\.rawValue).joined(separator: ", ")
        lines.append("Shortcuts: \(shortcuts) (\(settings.hotkeys.count) changed); held any time: \(always.isEmpty ? "none" : always); held for the game: \(HotKeys.shared.inGameHotkeyCount)")

        // The rest.
        lines.append("Updates: \(updateState), last checked \(AppUpdater.shared.lastChecked.map { Format.relative($0) } ?? "never"), can replace itself: \(AppUpdater.installBlocker() == nil ? "yes" : "no")")
        lines.append("Spell timers on the clipboard: \(yes(CooldownTracker.shared.clipboardIsOurs))")
        lines.append("Settings: text size \(String(format: "%.1f", settings.textScale)), opacity \(String(format: "%.2f", settings.overlayOpacity)), shop key toggle \(onOff(settings.showOnShopKey)), "
            + "copy timers as marked \(onOff(settings.autoCopySpellTimers)), runes on lock-in \(onOff(settings.autoImportRunes)), replace a rune page when full \(onOff(settings.replaceRunePageWhenFull)), season win rates from OP.GG \(onOff(settings.seasonRecordsFromOPGG)), item set \(onOff(settings.importItemSets)), spells \(onOff(settings.importSpells)), "
            + "auto-accept \(onOff(settings.autoAccept)), update check \(onOff(settings.checksForUpdates))")
        return lines
    }

    // MARK: - Pieces

    private struct ForeignWindow {
        let owner: String
        let bounds: CGRect
        let layer: Int
    }

    /// League's windows as the window server lists them: the owner, the frame and the level, which need no
    /// permission (a window's title would, and isn't read).
    private static func leagueWindows() -> [ForeignWindow] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        var found: [ForeignWindow] = []
        for entry in list {
            guard let owner = entry[kCGWindowOwnerName as String] as? String else { continue }
            let lowered = owner.lowercased()
            guard lowered.contains("league") || lowered.contains("riot") else { continue }
            let layer = entry[kCGWindowLayer as String] as? Int ?? 0
            var bounds = CGRect.zero
            if let dictionary = entry[kCGWindowBounds as String] as? NSDictionary, let parsed = CGRect(dictionaryRepresentation: dictionary as CFDictionary) {
                bounds = parsed
            }
            // Menus and tooltips are small; the game and the client are not.
            guard bounds.width >= 300, bounds.height >= 200 else { continue }
            found.append(ForeignWindow(owner: owner, bounds: bounds, layer: layer))
        }
        return found
    }

    private static var architecture: String {
        #if arch(arm64)
        return "Apple silicon"
        #else
        return "Intel"
        #endif
    }

    private static var updateState: String {
        switch AppUpdater.shared.state {
        case .idle: "not checked"
        case .checking: "checking"
        case .upToDate: "up to date"
        case .available(let update): "\(update.version) available"
        case .downloading(let update): "downloading \(update.version)"
        case .installing(let update): "installing \(update.version)"
        case .failed(let message): "failed (\(message))"
        }
    }

    private static func status(_ status: ConnectionStatus) -> String {
        switch status {
        case .searching: "not running"
        case .connected: "connected"
        case .demo: "preview"
        }
    }

    private static func names(_ panels: Set<OverlayPanelKind>) -> String {
        panels.isEmpty ? "none" : OverlayPanelKind.allCases.filter(panels.contains).map(\.title).joined(separator: ", ")
    }

    private static func rect(_ rect: CGRect) -> String {
        "\(Int(rect.width)) x \(Int(rect.height)) at \(Int(rect.minX)), \(Int(rect.minY))"
    }

    private static func yes(_ value: Bool) -> String { value ? "yes" : "no" }
    private static func onOff(_ value: Bool) -> String { value ? "on" : "off" }
    private static func number(_ value: Int?) -> String { value.map(String.init) ?? "-" }

    /// The home folder's name isn't the report's business.
    private static func tilde(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + String(path.dropFirst(home.count)) : path
    }

    private static func stamp(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
    }
}
