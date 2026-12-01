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
        var recommended: [String: Int] = [:]
        var result: [String] = []
        for key in order {
            let count = (recommended[key] ?? 0) + 1
            recommended[key] = count
            if count > (levels[key] ?? 0) { result.append(key) }
        }
        return result
    }

    /// What to say now, or nil when there is nothing to: the game reports no ability levels, OP.GG has no order, or
    /// the order (levels 1 to 15) is already behind you and the points left are forced.
    static func advice(order: [String], levels: [String: Int]?, championLevel: Int?, championId: String?) -> Advice? {
        guard var levels, let championLevel, championLevel >= 1, !order.isEmpty else { return nil }
        if let championId, unsupported.contains(championId) { return nil }
        if let championId, innateUltimate.contains(championId) {
            levels["R"] = max((levels["R"] ?? 0) - 1, 0)
        }
        var spent = 0
        for key in keys { spent += levels[key] ?? 0 }
        let unspent = max(championLevel - spent, 0)
        let missing = missing(order: order, levels: levels)
        var advice = Advice()
        advice.now = Array(missing.prefix(unspent))
        if unspent == 0, championLevel < 18, let next = missing.first {
            advice.next = next
            advice.nextLevel = championLevel + 1
        }
        return advice.isEmpty ? nil : advice
    }
}
