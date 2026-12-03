import AppKit
import Foundation
import Observation

/// Manual enemy summoner-spell timers. The player clicks a spell when they see it used; nothing
/// is detected automatically and ability cooldowns are never tracked.
@Observable @MainActor
final class CooldownTracker {
    static let shared = CooldownTracker()

    struct Key: Hashable {
        let player: String
        let slot: Int
    }

    /// Game time (seconds) at which each marked spell is back up.
    private(set) var readyAt: [Key: Double] = [:]
    private var gameId: Int?

    /// Ionian Boots of Lucidity grant Summoner Spell Haste.
    static let ionianBoots = 3158
    static let ionianHaste = 10.0
    /// Shave a little off so a spell is never shown as down when it might already be back.
    static let safetyMargin = 2.0

    func resetIfNewGame(_ id: Int?) {
        guard id != gameId else { return }
        gameId = id
        readyAt = [:]
        withdrawFromClipboard()
    }

    /// Marks a spell as just cast, or takes the mark back when it is still counting down. Returns whether it is
    /// marked now.
    @discardableResult
    func toggle(player: LivePlayer, slot: Int, spell: SummonerSpellInfo, now: Double) -> Bool {
        let key = Key(player: player.id, slot: slot)
        if let ready = readyAt[key], ready > now {
            readyAt[key] = nil
            return false
        }
        readyAt[key] = now + Self.cooldown(spell, for: player)
        return true
    }

    /// The real game's timers, kept while a preview borrows the tracker.
    @ObservationIgnored private var held: (gameId: Int?, readyAt: [Key: Double])?

    /// A preview is about to use the tracker in the middle of a real game: its timers are kept to put back.
    func setAside() {
        held = (gameId, readyAt)
    }

    /// The preview ended: its marks go, and the timers of a game that was set aside come back.
    func endPreview() {
        withdrawFromClipboard()
        gameId = held?.gameId
        readyAt = held?.readyAt ?? [:]
        held = nil
    }

    func remaining(player: LivePlayer, slot: Int, now: Double) -> Double? {
        guard let ready = readyAt[Key(player: player.id, slot: slot)], ready > now else { return nil }
        return ready - now
    }

    static func cooldown(_ spell: SummonerSpellInfo, for player: LivePlayer) -> Double {
        let haste = player.items.contains { $0.itemID == ionianBoots } ? ionianHaste : 0
        return max(spell.cooldown * 100 / (100 + haste) - safetyMargin, 0)
    }

    // MARK: - Sharing with the team

    /// A marked spell that is still down.
    struct Tracked: Equatable {
        var champion: String
        var spell: String
        /// Game time (seconds) at which it is back up.
        var readyAt: Double
    }

    /// The last copy, for the note the Spell Timers tile shows for a moment.
    struct CopyResult: Equatable {
        var date: Date
        /// How many spells were on the line; 0 when none was down, so nothing was copied.
        var count: Int
    }

    private(set) var lastCopy: CopyResult?
    /// How long the tile says what the last copy did.
    static let copyNoteDuration: TimeInterval = 2.5

    /// Where the line goes: the clipboard, except in diagnostics, which bring a pasteboard of their own.
    @ObservationIgnored var pasteboard: NSPasteboard = .general
    /// The line Lanewise last put on the clipboard, and the clipboard's change count right after: how a later update
    /// knows the player hasn't copied something else since.
    @ObservationIgnored private var ownLine: String?
    @ObservationIgnored private var ownChangeCount: Int?

    /// The clipboard still holds the line Lanewise put there.
    var clipboardIsOurs: Bool { ownLine != nil && ownChangeCount == pasteboard.changeCount }

    /// The marked spells still on cooldown, the first one back first.
    func tracked(enemies: [LivePlayer], now: Double) -> [Tracked] {
        var result: [Tracked] = []
        for enemy in enemies {
            for slot in 0..<2 {
                guard let ready = readyAt[Key(player: enemy.id, slot: slot)], ready > now else { continue }
                guard let spell = DataDragon.shared.spell(live: enemy.summonerSpells?.both[slot] ?? nil) else { continue }
                result.append(Tracked(champion: enemy.championName, spell: spell.name, readyAt: ready))
            }
        }
        return result.sorted { $0.readyAt < $1.readyAt }
    }

    /// The game time each of an enemy's marked spells is back, in the order of their two spells: "12:35". League's
    /// in-game chat takes no text copied outside the game, so this is what the player reads off the tile and types.
    func backAt(player: LivePlayer, now: Double) -> [String] {
        (0..<2).compactMap { slot in
            guard let ready = readyAt[Key(player: player.id, slot: slot)], ready > now else { return nil }
            return Self.clock(ready)
        }
    }

    /// A line with the game time each spell is back: "Yasuo Flash 12:35, Zed Ignite 14:02", to paste into Discord or
    /// another app (not League's own chat, which ignores the clipboard). nil when no marked spell is down.
    static func chatLine(_ tracked: [Tracked]) -> String? {
        guard !tracked.isEmpty else { return nil }
        return tracked.map { "\($0.champion) \($0.spell) \(clock($0.readyAt))" }.joined(separator: ", ")
    }

    private static func clock(_ seconds: Double) -> String {
        let total = max(Int(seconds), 0)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func write(_ line: String) {
        pasteboard.clearContents()
        pasteboard.setString(line, forType: .string)
        ownLine = line
        ownChangeCount = pasteboard.changeCount
    }

    /// Takes Lanewise's line off the clipboard if it is still there (the game ended, or every spell is back).
    /// Something the player copied since is left alone.
    func withdrawFromClipboard() {
        if clipboardIsOurs { pasteboard.clearContents() }
        ownLine = nil
        ownChangeCount = nil
    }

    /// Keeps the clipboard in step with the timers. `userAction` is the player marking a spell: the line is written
    /// whatever the clipboard holds. Otherwise (the in-game poll, or a mark taken back) only a line that is still
    /// Lanewise's is updated, so a spell that came back drops off, and something the player copied since is never
    /// replaced.
    func syncClipboard(enemies: [LivePlayer], now: Double, userAction: Bool) {
        guard userAction || clipboardIsOurs else { return }
        guard let line = Self.chatLine(tracked(enemies: enemies, now: now)) else {
            withdrawFromClipboard()
            return
        }
        if line != ownLine || !clipboardIsOurs { write(line) }
    }

    /// The enemies and the clock of the game that is on.
    private var liveContext: (enemies: [LivePlayer], now: Double)? {
        let monitor = GameMonitor.shared
        guard let live = monitor.live, let me = monitor.activeLivePlayer else { return nil }
        return (live.allPlayers.filter { $0.isBlueSide != me.isBlueSide }, monitor.estimatedGameTime())
    }

    /// The player marked a spell: with Copy timers as you mark them on, the clipboard now holds the line, ready to
    /// paste outside the game. (A mark taken back goes through `refreshClipboard`: it only ever shortens a line that is
    /// still on the clipboard.)
    func playerChangedTimers() {
        guard AppSettings.shared.autoCopySpellTimers, let context = liveContext else { return }
        syncClipboard(enemies: context.enemies, now: context.now, userAction: true)
    }

    /// The in-game poll, or a mark taken back: a spell that is no longer down drops off the line, while the line is
    /// still on the clipboard.
    func refreshClipboard() {
        guard AppSettings.shared.autoCopySpellTimers, clipboardIsOurs, let context = liveContext else { return }
        syncClipboard(enemies: context.enemies, now: context.now, userAction: false)
    }

    /// Puts the line for the enemy spells that are down right now on the clipboard (the button and ⌃⇧C).
    /// Returns how many spells are on the line.
    @discardableResult
    func copyChatLine() -> Int {
        var down: [Tracked] = []
        if let context = liveContext { down = tracked(enemies: context.enemies, now: context.now) }
        if let line = Self.chatLine(down) { write(line) }
        lastCopy = CopyResult(date: Date(), count: down.count)
        return down.count
    }

    /// "Copied 2 timers" or "No timers to copy", for a moment after a copy.
    func copyNote(at date: Date) -> String? {
        guard let lastCopy, date.timeIntervalSince(lastCopy.date) < Self.copyNoteDuration else { return nil }
        switch lastCopy.count {
        case 0: return "No timers to copy"
        case 1: return "Copied 1 timer"
        default: return "Copied \(lastCopy.count) timers"
        }
    }
}

enum CooldownFormat: String, CaseIterable, Identifiable {
    case seconds, minutesSeconds, minutes

    var id: String { rawValue }

    var label: String {
        switch self {
        case .seconds: "Seconds (245)"
        case .minutesSeconds: "m:ss (4:05)"
        case .minutes: "Minutes (4m)"
        }
    }

    func format(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.up))
        switch self {
        case .seconds: return "\(total)"
        case .minutesSeconds: return String(format: "%d:%02d", total / 60, total % 60)
        case .minutes: return total >= 60 ? "\(Int((Double(total) / 60).rounded(.up)))m" : "\(total)s"
        }
    }
}
