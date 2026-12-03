import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

/// Decides what the overlay shows and owns its two windows: Lanes (loading-screen scouting) and
/// the HUD, which stacks Spell Timers, CS/min, Objectives, ARAM Augments, Gold Diff and Next Item in one tile.
///
/// - Spell Timers, CS/min and Objectives stay up during a Summoner's Rift game (timers so they can be
///   clicked any time; CS/min because it's one small row).
/// - Gold Diff and Next Item appear while Tab is held (no permission needed), or always if
///   "Keep everything on screen" is on. The shop key can optionally toggle Next Item.
/// - Lanes shows on the loading screen, and in game while Tab is held.
/// - ARAM Mayhem augments show on the loading screen (own setting), and in game while Tab is held if the tile is on.
/// - The × on a tile hides it until the next game. Move mode (⌃⇧M) shows everything so it can be
///   dragged; positions are saved separately for Summoner's Rift, ARAM and Arena.
@Observable @MainActor
final class OverlayManager {
    static let shared = OverlayManager()

    /// Modules currently shown (the HUD renders the HUD modules in this set).
    private(set) var visiblePanels: Set<OverlayPanelKind> = []
    private(set) var tabHeld = false
    private(set) var shopLatched = false
    /// Windows hidden with their × button; cleared when the next game starts.
    private(set) var dismissed: Set<OverlayWindowKind> = []
    var isMoveMode = false {
        didSet {
            refresh()
            if !isMoveMode && !GameMonitor.shared.phase.isInGame { releaseWindows() }
        }
    }

    @ObservationIgnored private var windows: [OverlayWindowKind: OverlayWindow] = [:]
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var shopWasDown = false
    @ObservationIgnored private var escapeWasDown = false
    @ObservationIgnored private var layout = "sr"
    @ObservationIgnored private var prefetchedKey: String?
    /// Uptime of the last objective sound check (they run about once a second, off the key-polling tick).
    @ObservationIgnored private var lastAlertCheck = 0.0
    /// Diagnostics only: stands in for the Tab key (previews otherwise always show everything).
    @ObservationIgnored var debugTabOverride: Bool?
    /// Diagnostics only: the modules a snapshot shows instead of the saved ones (scenes never write settings).
    @ObservationIgnored var debugPanels: Set<OverlayPanelKind>?
    /// When this game's live data was first seen (system uptime), and which pictures of it the diagnostics report has.
    @ObservationIgnored private var liveSince: Double?
    @ObservationIgnored private var capturedSettled = false
    @ObservationIgnored private var capturedTab = false

    /// An overlay window if it exists, for the diagnostics report (asking never creates one).
    func window(ifCreated kind: OverlayWindowKind) -> OverlayWindow? { windows[kind] }

    /// Key polling only runs during a game; outside games Lanewise does no periodic overlay work
    /// and the windows are released.
    func handlePhase(_ phase: GamePhase) {
        HotKeys.shared.setInGameHotkeys(phase.isInGame)
        if phase.isInGame {
            startPolling()
        } else {
            stopPolling()
            if shopLatched { shopLatched = false }
            if tabHeld { tabHeld = false }
            if !dismissed.isEmpty { dismissed = [] }
            liveSince = nil
            capturedSettled = false
            capturedTab = false
            ObjectiveAlerts.shared.reset()
            if !isMoveMode { releaseWindows() }
        }
        refresh()
    }

    /// Hides a window until the next game (the × button).
    func dismiss(_ window: OverlayWindowKind) {
        dismissed.insert(window)
        refresh()
    }

    private func startPolling() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // The game is frontmost during play, so without this App Nap would throttle Tab detection.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Watching for the Tab key during a League game"
        )
    }

    private func stopPolling() {
        timer?.invalidate()
        timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private func releaseWindows() {
        for window in windows.values {
            window.orderOut(nil)
            window.close()
        }
        windows = [:]
    }

    private func tick() {
        let settings = AppSettings.shared
        let inGame = GameMonitor.shared.phase.isInGame
        let held = inGame && KeyState.isDown(kVK_Tab)
        if held != tabHeld { tabHeld = held }

        if inGame && settings.showOnShopKey {
            let shopDown = KeyState.isDown(settings.shopKeyCode)
            if shopDown && !shopWasDown { shopLatched.toggle() }
            shopWasDown = shopDown
            let escapeDown = KeyState.isDown(kVK_Escape)
            if escapeDown && !escapeWasDown && shopLatched { shopLatched = false }
            escapeWasDown = escapeDown
        } else if shopLatched {
            shopLatched = false
        }
        if inGame {
            let uptime = ProcessInfo.processInfo.systemUptime
            if uptime - lastAlertCheck >= 1 {
                lastAlertCheck = uptime
                ObjectiveAlerts.shared.check(now: GameMonitor.shared.estimatedGameTime())
            }
        }
        refresh()
        if inGame { keepDiagnostics() }
    }

    /// Two pictures of each game for Copy Diagnostics, taken after the windows were refreshed: one once the game has
    /// been live for 20 seconds, one the first time Tab is held (which replaces it: it shows more). A report asked for
    /// after the game couldn't see either.
    private func keepDiagnostics() {
        guard GameMonitor.shared.live != nil else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        let since = liveSince ?? uptime
        if liveSince == nil { liveSince = uptime }
        if tabHeld, !capturedTab {
            capturedTab = true
            capturedSettled = true
            DiagnosticsReport.captureInGame(reason: "with Tab held")
        } else if !capturedSettled, uptime - since >= 20 {
            capturedSettled = true
            DiagnosticsReport.captureInGame(reason: "20 seconds into the game")
        }
    }

    func desiredPanels() -> Set<OverlayPanelKind> {
        let monitor = GameMonitor.shared
        let settings = AppSettings.shared
        guard settings.overlayEnabled else { return [] }
        // Move mode shows every enabled module, even between games, so the windows can be placed.
        if isMoveMode { return settings.enabledPanels }
        guard monitor.phase.isInGame else { return [] }
        let demo = monitor.status == .demo
        if settings.onlyOverGame && !demo && !GameWindow.isFrontmost { return [] }

        let mode = monitor.gameMode
        let hasLive = monitor.live != nil
        let held = debugTabOverride ?? (tabHeld || settings.showAlways || demo)
        let shop = settings.showOnShopKey && shopLatched

        var result: Set<OverlayPanelKind> = []
        for panel in debugPanels ?? settings.enabledPanels where !dismissed.contains(panel.window.dismissGroup) {
            let supported: Bool
            switch panel {
            case .scout: supported = monitor.lobby != nil
            case .cooldowns: supported = hasLive && mode.showsCooldowns
            case .gold: supported = hasLive && mode.showsGold
            case .build: supported = mode.showsBuilds && monitor.myChampionId != nil
            case .farm: supported = hasLive && mode.isRift
            case .objectives: supported = hasLive && mode.isRift
            case .augments: supported = hasLive && mode.hasAugments && monitor.myChampionId != nil
            }
            guard supported else { continue }

            let visible: Bool
            switch panel {
            case .scout: visible = !hasLive || held      // the loading screen is when scouting matters most
            case .cooldowns, .farm: visible = true
            case .gold: visible = held
            case .build: visible = held || shop
            case .objectives: visible = true
            case .augments: visible = held
            }
            if visible { result.insert(panel) }
        }
        // The loading-screen augments have their own setting, so they show even with the Augments tile off
        // (in game they only show if it's on).
        if !hasLive, settings.showAugmentsOnLoading, mode.hasAugments, monitor.myChampionId != nil,
           !dismissed.contains(OverlayPanelKind.augments.window.dismissGroup) {
            result.insert(.augments)
        }
        return result
    }

    /// Recomputes which modules are visible without touching any windows.
    @discardableResult
    func updateVisibility() -> Set<OverlayPanelKind> {
        let desired = desiredPanels()
        if desired != visiblePanels { visiblePanels = desired }
        return desired
    }

    func refresh() {
        prefetchMeta()
        let desired = updateVisibility()
        let newLayout = GameMonitor.shared.gameMode.layoutKey
        if newLayout != layout {
            layout = newLayout
            for (kind, window) in windows where kind != .hudTab { window.useLayout(kind: kind, layout: layout) }
        }

        let alpha = AppSettings.shared.overlayOpacity
        for kind in [OverlayWindowKind.lanes, .hud] {
            if desired.contains(where: { $0.window == kind }) {
                let window = window(for: kind)
                // A full-screen game can change the display's resolution, which leaves a spot saved at the desktop's
                // size hanging off the edge. Not while arranging: a tile being dragged goes where it's dragged.
                if !isMoveMode { window.keepOnScreen() }
                show(window, alpha: alpha)
            } else if let window = windows[kind], window.isVisible {
                window.orderOut(nil)
            }
        }

        // The Tab section hangs under the HUD as a child window, so it moves with it.
        let hudShown = desired.contains { $0.window == .hud }
        if desired.contains(where: { $0.window == .hudTab }) {
            let hud = window(for: .hud)
            let tab = window(for: .hudTab)
            if hudShown {
                // Under the HUD, or beside it when the screen ends first (a full-screen game at a lower resolution
                // leaves less room below). Looked at again once the tile has its real size.
                let screen = hud.screen?.frame ?? NSScreen.main?.frame ?? hud.frame
                let wanted = OverlayWindow.tabOrigin(hud: hud.frame, tabSize: tab.frame.size, screen: screen)
                let moved = abs(tab.frame.minX - wanted.x) > 0.5 || abs(tab.frame.maxY - wanted.y) > 0.5
                if !tab.isVisible || (moved && !isMoveMode) { tab.setFrameTopLeftPoint(wanted) }
            } else {
                // On its own (ARAM): where the HUD would be, and wholly on the screen.
                if !tab.isVisible { tab.setFrameTopLeftPoint(NSPoint(x: hud.frame.minX, y: hud.frame.maxY)) }
                if !isMoveMode { tab.keepOnScreen() }
            }
            if hudShown && tab.parent == nil {
                hud.addChildWindow(tab, ordered: .above)
            } else if !hudShown, let parent = tab.parent {
                parent.removeChildWindow(tab)
            }
            show(tab, alpha: alpha)
        } else if let tab = windows[.hudTab], tab.isVisible {
            tab.parent?.removeChildWindow(tab)
            tab.orderOut(nil)
        }
    }

    /// Shows a window, and puts it back if anything knocked it off screen or behind the game.
    private func show(_ window: OverlayWindow, alpha: CGFloat) {
        if abs(window.alphaValue - alpha) > 0.001 { window.alphaValue = alpha }
        if !window.isVisible || !window.isOnActiveSpace || !window.occlusionState.contains(.visible) {
            window.orderFrontRegardless()
        }
    }

    /// Loads the player's champion data once per champion/role so Next Item is ready when Tab is held.
    private func prefetchMeta() {
        let monitor = GameMonitor.shared
        guard monitor.phase.isInGame, let champion = monitor.myChampionId else { return }
        let key = MetaStore.championKey(champion, monitor.myPosition, monitor.gameMode)
        guard key != prefetchedKey else { return }
        prefetchedKey = key
        let position = monitor.myPosition
        let mode = monitor.gameMode
        Task { await MetaStore.shared.ensureChampion(champion, position, mode) }
    }

    /// Puts every window back at its default spot for the current mode.
    func resetPositions() {
        for (kind, window) in windows where kind != .hudTab { window.placeAtDefault(kind: kind) }
    }

    private func window(for kind: OverlayWindowKind) -> OverlayWindow {
        if let existing = windows[kind] { return existing }
        let window = OverlayWindow(content: OverlayHost(window: kind))
        // The Tab section's position comes from the HUD above it.
        if kind != .hudTab { window.useLayout(kind: kind, layout: layout) }
        // Both windows take clicks: Spell Timers and the × buttons. They're small and sit at the
        // screen edge, and Lanes only shows on the loading screen or while Tab is held.
        window.ignoresMouseEvents = false
        windows[kind] = window
        return window
    }
}

/// Borderless, non-activating panel above the game in every window mode. It never becomes key, so
/// the game keeps keyboard focus even when a panel is clicked.
final class OverlayWindow: NSPanel {
    /// One level above the shield macOS puts over a display that an app has taken for itself, which is what League's
    /// Full Screen mode does (and above any window a game raises instead). The screen saver level used before sits
    /// under that shield, so the tiles were there but hidden. The cursor is drawn higher still.
    static let overlayLevel = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
    /// On every Space, alongside another app's full-screen window, and with every app under Stage Manager.
    static let overlayBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle,
    ]

    init<Content: View>(content: Content) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = Self.overlayLevel
        collectionBehavior = Self.overlayBehavior
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        appearance = NSAppearance(named: .darkAqua)

        let host = FirstMouseHostingView(rootView: AnyView(
            content.reportSize { [weak self] size in self?.fit(size) }
        ))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        contentView = host
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Resize to the SwiftUI content while keeping the top-left corner fixed.
    private func fit(_ size: CGSize) {
        guard size.width > 1, size.height > 1, size != frame.size else { return }
        var rect = frame
        let top = rect.maxY
        rect.size = size
        rect.origin.y = top - size.height
        setFrame(rect, display: true)
        invalidateShadow()
    }

    /// Where a tile of `frame` should sit so all of it is on a screen: where it is when it already fits on one,
    /// otherwise slid back inside the screen it overlaps most (the first one when it's on none). A tile bigger than
    /// the screen keeps its top-left corner in view.
    static func onScreen(_ frame: CGRect, screens: [CGRect]) -> CGRect {
        guard !screens.isEmpty, !screens.contains(where: { $0.contains(frame) }) else { return frame }
        var best = screens[0]
        var bestArea: CGFloat = -1
        for screen in screens {
            let overlap = screen.intersection(frame)
            let area: CGFloat = overlap.isNull ? 0 : overlap.width * overlap.height
            if area > bestArea {
                best = screen
                bestArea = area
            }
        }
        var result = frame
        let rightmost = best.maxX - frame.width
        result.origin.x = rightmost < best.minX ? best.minX : min(max(frame.minX, best.minX), rightmost)
        // Window coordinates grow upwards: the top edge is `maxY`.
        let highest = best.maxY - frame.height
        result.origin.y = highest < best.minY ? highest : min(max(frame.minY, best.minY), highest)
        return result
    }

    /// The top-left corner for the Tab section: hanging under the HUD when that fits on the HUD's screen, otherwise
    /// beside it (to the right, or to the left when the HUD is at the right edge) with the top edges level, lowered
    /// only as far as the tile needs to fit. With no room anywhere it stays under the HUD.
    static func tabOrigin(hud: CGRect, tabSize: CGSize, screen: CGRect, gap: CGFloat = 6) -> CGPoint {
        let under = CGPoint(x: hud.minX, y: hud.minY - gap)
        if under.y - tabSize.height >= screen.minY { return under }
        var top = hud.maxY
        if top - tabSize.height < screen.minY { top = screen.minY + tabSize.height }
        top = min(top, screen.maxY)
        let right = hud.maxX + gap
        if right + tabSize.width <= screen.maxX { return CGPoint(x: right, y: top) }
        let left = hud.minX - gap - tabSize.width
        if left >= screen.minX { return CGPoint(x: left, y: top) }
        return under
    }

    /// Moves the tile back onto a screen if part of it is off every one of them.
    func keepOnScreen() {
        let fitted = Self.onScreen(frame, screens: NSScreen.screens.map(\.frame))
        if fitted != frame { setFrame(fitted, display: true) }
    }

    func useLayout(kind: OverlayWindowKind, layout: String) {
        // "v2": the HUD moved to the left side, so earlier saved spots shouldn't carry over.
        let name = "Lanewise.overlay.v2.\(kind.rawValue).\(layout)"
        setFrameAutosaveName("")
        if !setFrameUsingName(name) { placeAtDefault(kind: kind) }
        setFrameAutosaveName(name)
    }

    /// Lanes top-right. The HUD down the left edge, starting just below where League shows the
    /// death recap (about a third of the way down the screen).
    func placeAtDefault(kind: OverlayWindowKind) {
        guard let screen = (NSScreen.main ?? NSScreen.screens.first)?.frame else { return }
        let point: NSPoint = switch kind {
        case .lanes: NSPoint(x: screen.maxX - 430, y: screen.maxY - 40)
        case .hud, .hudTab: NSPoint(x: screen.minX + 10, y: screen.maxY - screen.height * 0.33)
        }
        setFrameTopLeftPoint(point)
    }
}

/// Lets clicks reach SwiftUI controls in a window that never becomes key.
final class FirstMouseHostingView: NSHostingView<AnyView> {
    required init(rootView: AnyView) {
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct ContentSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    // Siblings that don't set the key report .zero; don't let them overwrite the measured size.
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

extension View {
    /// Lays the view out at its ideal size and reports that size whenever it changes.
    func reportSize(_ action: @escaping (CGSize) -> Void) -> some View {
        fixedSize()
            .background(GeometryReader { Color.clear.preference(key: ContentSizeKey.self, value: $0.size) })
            .onPreferenceChange(ContentSizeKey.self) { action($0) }
    }
}

enum KeyState {
    /// Reads whether a key is held. Tab works without permissions; letter keys need Input Monitoring.
    static func isDown(_ code: Int) -> Bool {
        CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(code))
    }

    static var hasInputMonitoring: Bool { CGPreflightListenEventAccess() }

    @discardableResult
    static func requestInputMonitoring() -> Bool { CGRequestListenEventAccess() }
}

enum GameWindow {
    /// True when League (or Lanewise itself) is the frontmost app, so panels don't float over
    /// other apps when the player alt-tabs out of a game.
    @MainActor
    static var isFrontmost: Bool {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier { return true }
        let id = app.bundleIdentifier?.lowercased() ?? ""
        let name = app.localizedName?.lowercased() ?? ""
        return id.contains("riotgames") || name.contains("league of legends")
    }
}
