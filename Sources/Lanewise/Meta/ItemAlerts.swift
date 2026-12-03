import Foundation
import Observation

/// A short note in the HUD's header when your lane opponent finishes an item: something the scoreboard shows to
/// everyone, said once. Nothing is predicted and nothing is advised. Fed by the in-game poll; Summoner's Rift only,
/// since it follows the lane opponent.
@Observable @MainActor
final class ItemAlerts {
    static let shared = ItemAlerts()

    struct Note: Equatable {
        /// The opponent's champion, for the portrait.
        var champion: Int?
        var item: Int
        var at: Date
    }

    private(set) var latest: Note?
    /// How long a note stays in the header.
    static let shownFor: TimeInterval = 20

    /// The opponent whose items are being followed, and the finished ones seen so far.
    @ObservationIgnored private var opponent: String?
    @ObservationIgnored private var known: [Int]?

    /// An item worth a note: built from components and costing what a completed item costs. Boots and the parts on
    /// the way to an item don't count.
    static func isFinished(_ item: ItemInfo?) -> Bool {
        guard let item else { return false }
        return !item.from.isEmpty && item.total >= 2000
    }

    /// The finished items in `current` that weren't in `previous`, a second copy of an item included.
    static func finished(previous: [Int], current: [Int], isFinished: (Int) -> Bool) -> [Int] {
        var remaining = previous
        var new: [Int] = []
        for item in current where isFinished(item) {
            if let index = remaining.firstIndex(of: item) {
                remaining.remove(at: index)
            } else {
                new.append(item)
            }
        }
        return new
    }

    /// What the poll saw the lane opponent holding. The first look at an opponent only takes stock (a game joined
    /// late shouldn't announce everything they own), and a different opponent starts over.
    func ingest(opponent player: LivePlayer?, now: Date = Date()) {
        guard AppSettings.shared.enemyItemNotes, let player else { return }
        let items = player.items.map(\.itemID).filter { Self.isFinished(DataDragon.shared.item($0)) }
        defer {
            opponent = player.id
            known = items
        }
        guard opponent == player.id, let known else { return }
        let new = Self.finished(previous: known, current: items) { _ in true }
        if let item = new.last {
            latest = Note(champion: DataDragon.shared.championKey(live: player), item: item, at: now)
        }
    }

    /// The note to show at `date`, if one is fresh.
    func note(at date: Date) -> Note? {
        guard let latest, date.timeIntervalSince(latest.at) < Self.shownFor, date >= latest.at.addingTimeInterval(-1) else { return nil }
        return latest
    }

    /// The game is over.
    func reset() {
        opponent = nil
        known = nil
        if latest != nil { latest = nil }
    }

    /// Snapshots only: shows a note without a game.
    func showForPreview(champion: Int?, item: Int) {
        latest = Note(champion: champion, item: item, at: Date())
    }
}
