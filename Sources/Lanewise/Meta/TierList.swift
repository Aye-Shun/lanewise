import Foundation

/// How the Champions screen orders a role's list.
enum TierListSort: String, CaseIterable, Identifiable {
    case tier, win, pick, ban

    var id: String { rawValue }

    var label: String {
        switch self {
        case .tier: "Tier"
        case .win: "Win rate"
        case .pick: "Pick rate"
        case .ban: "Ban rate"
        }
    }
}

/// A champion in a role: what the Champions screen has open.
struct ChampionRef: Hashable {
    var champion: Int
    var position: MetaPosition
}

/// The Champions screen's list: OP.GG's lane meta for one role in the chosen order, or every role's rows that match
/// a search. Pure, so the diagnostics can check it.
enum TierList {
    /// Places a champion moved since last patch; positive is up the list. nil when last patch didn't list it in this role.
    static func movement(_ entry: LaneMetaEntry) -> Int? {
        guard let rank = entry.rank, let before = entry.rankPrevPatch else { return nil }
        return before - rank
    }

    /// Letters and digits only, lowercased and without accents: "kaisa" finds Kai'Sa and "nunu w" finds Nunu & Willump.
    static func searchKey(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return folded.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// One role's rows, best first for the chosen order. Ties (OP.GG rounds pick and ban rates to a whole percent) keep
    /// the tier order.
    static func ordered(_ entries: [LaneMetaEntry], by sort: TierListSort) -> [LaneMetaEntry] {
        func value(_ entry: LaneMetaEntry) -> Double {
            switch sort {
            case .tier: return 0
            case .win: return entry.winRate ?? -1
            // Within a role the games played order champions as the pick rate does, without the rounding.
            case .pick: return Double(entry.play ?? -1)
            case .ban: return entry.banRate ?? -1
            }
        }
        return entries.sorted { first, second in
            let left = value(first)
            let right = value(second)
            if left != right { return left > right }
            let firstRank = first.rank ?? Int.max
            let secondRank = second.rank ?? Int.max
            if firstRank != secondRank { return firstRank < secondRank }
            return first.champion < second.champion
        }
    }

    /// The rows to show. With nothing typed: `position`'s list in the chosen order. With a search: the rows of every role
    /// whose champion matches. Names that start with it come first, then the most played champions, and a champion's
    /// roles stay together, most played first.
    static func rows(_ laneMeta: [MetaPosition: [LaneMetaEntry]], position: MetaPosition, sort: TierListSort,
                     query: String, name: (Int) -> String?) -> [LaneMetaEntry] {
        let wanted = searchKey(query)
        guard !wanted.isEmpty else { return ordered(laneMeta[position] ?? [], by: sort) }
        var matches: [(entry: LaneMetaEntry, starts: Bool)] = []
        // A champion's games in its most-played role: what orders the champions.
        var most: [Int: Int] = [:]
        for role in MetaPosition.allCases {
            for entry in laneMeta[role] ?? [] {
                let key = searchKey(name(entry.champion) ?? "")
                guard key.contains(wanted) else { continue }
                matches.append((entry, key.hasPrefix(wanted)))
                most[entry.champion] = max(most[entry.champion] ?? 0, entry.play ?? 0)
            }
        }
        let sorted = matches.sorted { first, second in
            if first.starts != second.starts { return first.starts }
            if first.entry.champion != second.entry.champion {
                let firstMost = most[first.entry.champion] ?? 0
                let secondMost = most[second.entry.champion] ?? 0
                if firstMost != secondMost { return firstMost > secondMost }
                return first.entry.champion < second.entry.champion
            }
            return (first.entry.play ?? 0) > (second.entry.play ?? 0)
        }
        return sorted.map(\.entry)
    }

    /// The champions of a role that climbed and fell the most places since last patch, the biggest move first.
    /// A champion that wasn't listed last patch has no move to speak of.
    static func movers(_ entries: [LaneMetaEntry], count: Int = 4) -> (up: [LaneMetaEntry], down: [LaneMetaEntry]) {
        var moved: [(entry: LaneMetaEntry, places: Int)] = []
        for entry in entries {
            if let places = movement(entry), places != 0 { moved.append((entry, places)) }
        }
        let ordered = moved.sorted { first, second in
            if abs(first.places) != abs(second.places) { return abs(first.places) > abs(second.places) }
            return (first.entry.rank ?? Int.max) < (second.entry.rank ?? Int.max)
        }
        let up = ordered.filter { $0.places > 0 }.prefix(count).map(\.entry)
        let down = ordered.filter { $0.places < 0 }.prefix(count).map(\.entry)
        return (Array(up), Array(down))
    }

    /// The roles OP.GG lists a champion in, most played first.
    static func roles(of champion: Int, in laneMeta: [MetaPosition: [LaneMetaEntry]]) -> [LaneMetaEntry] {
        var found: [LaneMetaEntry] = []
        for role in MetaPosition.allCases {
            if let entry = laneMeta[role]?.first(where: { $0.champion == champion }) { found.append(entry) }
        }
        return found.sorted { ($0.play ?? 0) > ($1.play ?? 0) }
    }
}
