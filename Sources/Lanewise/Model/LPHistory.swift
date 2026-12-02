import Foundation

/// Your position on the ranked ladder game by game, worked back from your rank now with the LP change Lanewise
/// recorded after each ranked game. Without a rank to start from it is the running total of those changes.
/// The ladder counts 100 LP per division below Master and plain LP from there up (`ladderPoints`).
struct LPHistory: Equatable {
    struct Point: Equatable, Identifiable {
        /// The game's id.
        let id: Int
        let endedAt: Date
        let win: Bool
        /// LP won or lost in this game.
        let delta: Int
        /// Ladder points once the game was over.
        let after: Int
    }

    static let soloQueue = 420
    static let flexQueue = 440
    /// How many games the graph shows at most.
    static let limit = 60

    /// Oldest first.
    let points: [Point]
    /// Ladder points before the first game shown.
    let start: Int
    /// The points are real ladder positions (a rank is known); otherwise they are a running total from zero.
    let isAbsolute: Bool

    /// `games` in any order; only this queue's games that aren't remakes and have an LP change count.
    init(games: [SessionStore.Game], queue: Int, current: RankInfo?, limit: Int = LPHistory.limit) {
        let ranked = games
            .filter { $0.queueId == queue && !$0.remake && $0.lpDelta != nil }
            .sorted { $0.endedAt > $1.endedAt }
            .prefix(limit)
        let anchor: Int? = current.flatMap { $0.isRanked ? Self.ladderPoints($0) : nil }
        isAbsolute = anchor != nil
        // Without a rank the line ends wherever the changes add up to, having started at zero.
        var after: Int = anchor ?? ranked.reduce(0) { $0 + ($1.lpDelta ?? 0) }
        var newestFirst: [Point] = []
        for game in ranked {
            let delta = game.lpDelta ?? 0
            newestFirst.append(Point(id: game.id, endedAt: game.endedAt, win: game.win, delta: delta, after: after))
            after -= delta
        }
        points = newestFirst.reversed()
        start = after
    }

    var isEmpty: Bool { points.isEmpty }
    /// Ladder points now (after the newest game).
    var end: Int { points.last?.after ?? start }
    /// Net LP over the games shown.
    var net: Int { end - start }
    var highest: Int { max(start, points.map(\.after).max() ?? start) }
    var lowest: Int { min(start, points.map(\.after).min() ?? start) }

    private static let tiers = ["IRON", "BRONZE", "SILVER", "GOLD", "PLATINUM", "EMERALD", "DIAMOND", "MASTER", "GRANDMASTER", "CHALLENGER"]
    private static let divisions = ["IV", "III", "II", "I"]
    /// Where Master starts: seven tiers of four divisions.
    static let apexStart = 7 * 400

    /// Position on the ladder: 100 LP per division below Master, plain LP from Master up.
    static func ladderPoints(_ rank: RankInfo) -> Int? {
        guard let tier = tiers.firstIndex(of: rank.tier) else { return nil }
        if tier >= 7 { return apexStart + rank.leaguePoints }
        let division = divisions.firstIndex(of: rank.division) ?? 0
        return tier * 400 + division * 100 + rank.leaguePoints
    }

    /// The rank at a ladder position: ("Gold II", 54), or ("Master+", 312) from Master up, where the three top tiers
    /// share one LP count. Positions below Iron IV read as Iron IV 0.
    static func rank(at ladderPoints: Int) -> (title: String, lp: Int) {
        let points = max(ladderPoints, 0)
        if points >= apexStart { return ("Master+", points - apexStart) }
        let tier = tiers[points / 400].capitalized
        return ("\(tier) \(divisions[(points % 400) / 100])", points % 100)
    }

    /// "G2", "P4", "M+": for the graph's lines.
    static func shortRank(at ladderPoints: Int) -> String {
        let points = max(ladderPoints, 0)
        if points >= apexStart { return "M+" }
        let letters = ["I", "B", "S", "G", "P", "E", "D"]
        return letters[points / 400] + String(4 - (points % 400) / 100)
    }

    /// The horizontal lines of the graph: every division boundary inside the range when the points are ladder
    /// positions (every 100 LP from Master up), otherwise round steps of the running total. At most about six.
    static func gridLines(lowest: Int, highest: Int) -> [Int] {
        let span = max(highest - lowest, 1)
        var step = 100
        while span / step > 6 { step *= 2 }
        let first = Int((Double(lowest) / Double(step)).rounded(.up)) * step
        var lines: [Int] = []
        var value = first
        while value <= highest {
            lines.append(value)
            value += step
        }
        return lines
    }
}
