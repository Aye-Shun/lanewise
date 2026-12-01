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
    }

    func toggle(player: LivePlayer, slot: Int, spell: SummonerSpellInfo, now: Double) {
        let key = Key(player: player.id, slot: slot)
        if let ready = readyAt[key], ready > now {
            readyAt[key] = nil
        } else {
            readyAt[key] = now + Self.cooldown(spell, for: player)
        }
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

    /// A line for team chat with the game time each spell is back: "Yasuo Flash 12:35, Zed Ignite 14:02".
    /// nil when no marked spell is down.
    static func chatLine(_ tracked: [Tracked]) -> String? {
        guard !tracked.isEmpty else { return nil }
        return tracked.map { "\($0.champion) \($0.spell) \(clock($0.readyAt))" }.joined(separator: ", ")
    }

    private static func clock(_ seconds: Double) -> String {
        let total = max(Int(seconds), 0)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Puts the line for the enemy spells that are down right now on the clipboard, to paste into team chat.
    /// Only ever on the button or ⌃⇧C: nothing is copied on its own. Returns how many spells are on the line.
    @discardableResult
    func copyChatLine() -> Int {
        let monitor = GameMonitor.shared
        var down: [Tracked] = []
        if let live = monitor.live, let me = monitor.activeLivePlayer {
            let enemies = live.allPlayers.filter { $0.isBlueSide != me.isBlueSide }
            down = tracked(enemies: enemies, now: monitor.estimatedGameTime())
        }
        if let line = Self.chatLine(down) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(line, forType: .string)
        }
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
