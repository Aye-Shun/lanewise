import AppKit

/// The optional heads-up sound before an objective respawns (Dragon, Baron and inhibitors). There is no timer here:
/// `OverlayManager`'s tick calls `check(now:)` about once a second, and only during a game. It also plays in the
/// In-Game Preview, the one way to hear it without a game, and when League is behind another window.
@MainActor
final class ObjectiveAlerts {
    static let shared = ObjectiveAlerts()

    /// Plays the sound. The diagnostics swap it for a counter so they stay quiet.
    var playSound: () -> Void = { NSSound(named: "Glass")?.play() }

    private struct Alert: Hashable {
        let kind: ObjectiveTimer.Kind
        let readyAt: Int
    }

    /// Timers that already sounded, so each one does once.
    private var sounded: Set<Alert> = []

    /// Sounds once for each timer that is within `objectiveSoundLead` seconds of being up. Quiet when the tile
    /// was hidden with its × (that hides it until the next game).
    func check(now: Double) {
        let settings = AppSettings.shared
        let monitor = GameMonitor.shared
        guard settings.objectiveSound, settings.overlayEnabled, settings.isEnabled(.objectives),
              monitor.live != nil, monitor.gameMode.isRift,
              !OverlayManager.shared.dismissed.contains(OverlayPanelKind.objectives.window.dismissGroup) else { return }
        let timers = ObjectiveTimers.compute(LiveEventLog.shared.entries, now: now, mode: monitor.gameMode)
        _ = check(timers, now: now, lead: Double(settings.objectiveSoundLead))
    }

    /// Returns how many sounds played.
    @discardableResult
    func check(_ timers: [ObjectiveTimer], now: Double, lead: Double) -> Int {
        var played = 0
        for timer in timers {
            let remaining = timer.readyAt - now
            guard remaining > 0, remaining <= lead else { continue }
            if sounded.insert(Alert(kind: timer.kind, readyAt: Int(timer.readyAt.rounded()))).inserted {
                playSound()
                played += 1
            }
        }
        return played
    }

    /// A new game: the same times can come round again.
    func reset() {
        sounded = []
    }
}
