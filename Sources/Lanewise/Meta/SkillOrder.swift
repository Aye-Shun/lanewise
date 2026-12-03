import Foundation

/// Which skill to level next: OP.GG's level-by-level order for the champion, held against the points the game says
/// you have spent. Facts from the live game only: nothing is shown until the match is live.
enum SkillOrder {
    static let keys = ["Q", "W", "E", "R"]

    /// Champions (Data Dragon ids) that start with a point in R they never spent: the game reports it, OP.GG's order
    /// doesn't count it.
    static let innateUltimate: Set<String> = ["Elise", "Jayce", "Karma", "Nidalee"]
    /// Aphelios puts his points into stats, not abilities, so there is no order to follow.
    static let unsupported: Set<String> = ["Aphelios"]

    struct Advice: Equatable {
        /// The skills for the points waiting to be spent, in order; empty when none are.
        var now: [String] = []
        /// The skill for the next level-up, when nothing is waiting and OP.GG's order reaches that far.
        var next: String?
        /// The champion level `next` comes at.
        var nextLevel: Int?

        var isEmpty: Bool { now.isEmpty && next == nil }
    }

    /// The recommended points not taken yet, earliest first. A player who strayed from the order is led back to it:
    /// the first recommended point they are missing comes first.
    static func missing(order: [String], levels: [String: Int]) -> [String] {
        pending(order: order, levels: levels).map(\.key)
    }

    /// The same, with where each point sits in the order (0 is the point for level 1).
    private static func pending(order: [String], levels: [String: Int]) -> [(index: Int, key: String)] {
        var recommended: [String: Int] = [:]
        var result: [(index: Int, key: String)] = []
        for (index, key) in order.enumerated() {
            let count = (recommended[key] ?? 0) + 1
            recommended[key] = count
            if count > (levels[key] ?? 0) { result.append((index, key)) }
        }
        return result
    }

    /// Whether the game lets a skill reach `rank` at `level`: the ultimate at 6, 11 and 16, the others one rank every
    /// two levels. Only asked about a point taken ahead of the order (a bonus point), where the order itself doesn't
    /// show it can be taken yet; a champion with looser rules is at worst pointed to the next skill instead.
    static func allowed(_ key: String, rank: Int, level: Int) -> Bool {
        guard rank >= 1 else { return true }
        if key == "R" { return rank <= 3 && level >= [6, 11, 16][rank - 1] }
        return rank <= 5 && level >= 2 * rank - 1
    }

    /// The first `count` pending points that can be taken at `level`. A point the order has at or before that level
    /// can be; one from further on has to pass `allowed`.
    private static func takeable(_ pending: [(index: Int, key: String)], levels: [String: Int], level: Int, count: Int) -> [String] {
        var ranks = levels
        var result: [String] = []
        for entry in pending where result.count < count {
            let rank = (ranks[entry.key] ?? 0) + 1
            if entry.index >= level, !allowed(entry.key, rank: rank, level: level) { continue }
            ranks[entry.key] = rank
            result.append(entry.key)
        }
        return result
    }

    /// The points the player put in themselves: the game's levels without a point they never spent.
    private static func chosen(_ levels: [String: Int], championId: String?) -> [String: Int] {
        var levels = levels
        if let championId, innateUltimate.contains(championId) {
            levels["R"] = max((levels["R"] ?? 0) - 1, 0)
        }
        return levels
    }

    /// Points spent beyond the champion's level: a skill point that didn't come from a level-up (Triple Tonic's
    /// Elixir of Skill gives one). 0 when there is none, or nothing to go by.
    static func surplus(levels: [String: Int]?, championLevel: Int?, championId: String?) -> Int {
        guard let levels, let championLevel, championLevel >= 1 else { return 0 }
        let own = chosen(levels, championId: championId)
        var spent = 0
        for key in keys { spent += own[key] ?? 0 }
        return max(spent - championLevel, 0)
    }

    /// What to say now, or nil when there is nothing to: the game reports no ability levels, OP.GG has no order, or
    /// the order (levels 1 to 15) is already behind you and the points left are forced. `bonusPoints` is the most
    /// `surplus` has been this game: points to spend on top of one per level.
    static func advice(order: [String], levels: [String: Int]?, championLevel: Int?, championId: String?, bonusPoints: Int = 0) -> Advice? {
        guard let reported = levels, let championLevel, championLevel >= 1, !order.isEmpty else { return nil }
        if let championId, unsupported.contains(championId) { return nil }
        let levels = chosen(reported, championId: championId)
        var spent = 0
        for key in keys { spent += levels[key] ?? 0 }
        let unspent = max(championLevel + max(bonusPoints, 0) - spent, 0)
        let pending = pending(order: order, levels: levels)
        var advice = Advice()
        advice.now = takeable(pending, levels: levels, level: championLevel, count: unspent)
        if unspent == 0, championLevel < 18, let next = takeable(pending, levels: levels, level: championLevel + 1, count: 1).first {
            advice.next = next
            advice.nextLevel = championLevel + 1
        }
        return advice.isEmpty ? nil : advice
    }
}
