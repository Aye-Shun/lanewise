import Foundation

enum LaneCertainty {
    /// The game or client says which champion plays this lane.
    case known
    /// Worked out from the enemy picks alone (ranked champ select hides everyone's role).
    case predicted
}

struct LaneOpponent: Equatable {
    var champion: Int
    var position: MetaPosition
    var certainty: LaneCertainty
}

/// Who the player's lane opponent is, before the game tells them. Champion ids only: nothing here
/// looks at a name or a profile, so hidden ranked champ select stays hidden.
@MainActor
enum LanePrediction {
    /// Gives every enemy a position: the known ones as they are, the rest spread over the open positions
    /// so that the champions' role rates (OP.GG's share of each champion's games per position) add up to the
    /// most. Enemies with no rate in any open position are left out, except that once all five picks are in, the one
    /// enemy and the one position still unmatched go together (an off-meta pick in a lane). `fallback` (a
    /// champion's main position) stands in when the role rates haven't loaded.
    static func assign(enemies: [(champion: Int, position: MetaPosition?)], roleRates: [Int: [MetaPosition: Double]],
                       fallback: [Int: MetaPosition]) -> [Int: MetaPosition] {
        var result: [Int: MetaPosition] = [:]
        for enemy in enemies { if let position = enemy.position { result[enemy.champion] = position } }

        let taken = Set(result.values)
        let free = MetaPosition.allCases.filter { !taken.contains($0) }
        let open = Array(enemies.filter { $0.position == nil }.map(\.champion).prefix(free.count))
        func rate(_ champion: Int, _ position: MetaPosition) -> Double {
            if let rates = roleRates[champion] { return rates[position] ?? 0 }
            return fallback[champion] == position ? 1 : 0
        }

        var best: (score: Double, positions: [Int: MetaPosition]) = (-1, [:])
        func search(_ index: Int, _ used: Set<MetaPosition>, _ score: Double, _ positions: [Int: MetaPosition]) {
            guard index < open.count else {
                if score > best.score { best = (score, positions) }
                return
            }
            for position in free where !used.contains(position) {
                var next = positions
                next[open[index]] = position
                search(index + 1, used.union([position]), score + rate(open[index], position), next)
            }
        }
        search(0, [], 0, [:])
        for (champion, position) in best.positions where rate(champion, position) > 0 { result[champion] = position }

        // Nobody is left to take the last lane but the last champion, whatever the lane meta lists for them.
        let left = open.filter { result[$0] == nil }
        let spare = free.filter { !result.values.contains($0) }
        if enemies.count == MetaPosition.allCases.count, left.count == 1, spare.count == 1 { result[left[0]] = spare[0] }
        return result
    }

    /// The enemy in the player's lane (`position` when the player has neither an assigned nor a chosen role),
    /// from the best source available: the live game, then the loading screen's lobby, then champ select.
    static func laneOpponent(_ monitor: GameMonitor, _ store: MetaStore, position override: MetaPosition? = nil) -> LaneOpponent? {
        guard let position = monitor.myLane ?? override else { return nil }
        if let live = monitor.laneOpponentLive, let champion = DataDragon.shared.championKey(live: live) {
            return LaneOpponent(champion: champion, position: position, certainty: .known)
        }

        let slots: [PlayerSlot]
        if monitor.phase == .champSelect {
            slots = monitor.enemyChampSelect
        } else if let lobby = monitor.lobby {
            slots = monitor.myTeamIsBlue ? lobby.red : lobby.blue
        } else {
            return nil
        }
        let enemies = slots.compactMap { slot in slot.championId.map { (champion: $0, position: MetaPosition(clientPosition: slot.position)) } }
        let assigned = assign(enemies: enemies, roleRates: store.roleRates, fallback: store.primaryPositions)
        guard let champion = enemies.first(where: { assigned[$0.champion] == position })?.champion else { return nil }
        let known = enemies.first { $0.champion == champion }?.position == position
        return LaneOpponent(champion: champion, position: position, certainty: known ? .known : .predicted)
    }
}
