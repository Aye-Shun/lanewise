import Foundation

/// Your champions by role, from your Summoner's Rift games, your mastery and OP.GG's lane meta. Pure: the caller
/// hands in the games, the mastery and a way to look up the lane meta, so nothing here fetches.
struct ChampionPoolReport {
    /// A champion in one role: your results with it (none when it's only in your mastery list), your mastery,
    /// and where OP.GG's lane meta puts it this patch.
    struct Pick: Identifiable, Hashable {
        let champion: Int
        let role: MetaPosition
        let games, wins, kills, deaths, assists: Int
        let mastery: MasteryInfo?
        let meta: LaneMetaEntry?

        var id: String { "\(champion)|\(role.rawValue)" }
        var winrate: Double? { games > 0 ? Double(wins) / Double(games) : nil }
        var kda: Double? { games > 0 ? Double(kills + assists) / Double(max(deaths, 1)) : nil }
        var deathsPerGame: Double? { games > 0 ? Double(deaths) / Double(games) : nil }
    }

    /// A champion across all its roles whose results pull your win rate down.
    struct Drag: Identifiable, Hashable {
        let champion: Int
        /// The role you play it in most, when known.
        let role: MetaPosition?
        let games, wins: Int
        /// Your win rate over every counted game.
        let average: Double

        var id: Int { champion }
        var winrate: Double { Double(wins) / Double(max(games, 1)) }
        /// Percentage points under your average.
        var gap: Int { Int(((average - winrate) * 100).rounded()) }
    }

    struct RoleShare: Hashable {
        let role: MetaPosition
        let games: Int
    }

    /// Summoner's Rift games counted: remakes, bot games and other modes are left out.
    let games: Int
    let wins: Int
    /// Distinct champions in those games.
    let champions: Int
    /// The roles you played, most games first.
    let roles: [RoleShare]
    let byRole: [MetaPosition: [Pick]]
    let strongThisPatch: [Pick]
    let dragDown: [Drag]

    var winrate: Double? { games > 0 ? Double(wins) / Double(games) : nil }

    static let perRole = 6
    static let strongLimit = 5
    static let dragDownLimit = 4
    /// Games with a champion before it can be said to drag you down.
    static let minDragDownGames = 5
    /// Mastery level that puts a champion you haven't played lately in your pool.
    static let minMasteryLevel = 5

    private static let botQueues: Set<Int> = [830, 840, 850, 870, 880, 890, 2000, 2010, 2020]

    /// Whether a game belongs in the pool: a real Summoner's Rift game against players.
    static func counts(_ game: HistoryGame) -> Bool {
        guard !game.isRemake else { return false }
        if let queue = game.queueId, queue == 0 || botQueues.contains(queue) { return false }
        return GameMode(mapId: game.mapId, queueId: game.queueId).isRift
    }

    /// OP.GG's lane meta calls a champion strong in a role when it is tier 1 or 2 there, or tier 3 and climbing
    /// fast, and the role is one it is really played in.
    static func isStrong(_ meta: LaneMetaEntry?) -> Bool {
        guard let meta, let tier = meta.tier, !meta.isRip, (meta.roleRate ?? 1) >= 0.15 else { return false }
        return tier <= 2 || (tier == 3 && (rise(meta) ?? 0) >= 5)
    }

    /// Places climbed in the lane meta since the last patch.
    static func rise(_ meta: LaneMetaEntry) -> Int? {
        guard let rank = meta.rank, let before = meta.rankPrevPatch else { return nil }
        return before - rank
    }

    private struct Tally {
        var games = 0, wins = 0, kills = 0, deaths = 0, assists = 0

        mutating func add(_ player: HistoryPlayer) {
            games += 1
            wins += player.win ? 1 : 0
            kills += player.kills
            deaths += player.deaths
            assists += player.assists
        }
    }

    private struct Slot: Hashable {
        let champion: Int
        let role: MetaPosition
    }

    /// `primaryRole` is a champion's most-played role in the lane meta: the stand-in when the client didn't
    /// say which role a game was played in (its lane guess is often NONE), and the role of champions you
    /// only have mastery on.
    init(games history: [HistoryGame], mastery: [Int: MasteryInfo]?,
         laneMeta: (Int, MetaPosition) -> LaneMetaEntry?, primaryRole: (Int) -> MetaPosition?) {
        let counted = history.filter(Self.counts)
        games = counted.count
        wins = counted.filter(\.me.win).count
        let average = counted.isEmpty ? 0.5 : Double(wins) / Double(counted.count)

        var overall: [Int: Tally] = [:]
        var slots: [Slot: Tally] = [:]
        var roleGames: [MetaPosition: Int] = [:]
        var championRoles: [Int: [MetaPosition: Int]] = [:]
        for game in counted {
            let me = game.me
            overall[me.championId, default: Tally()].add(me)
            guard let role = MetaPosition(clientPosition: me.position) ?? primaryRole(me.championId) else { continue }
            slots[Slot(champion: me.championId, role: role), default: Tally()].add(me)
            roleGames[role, default: 0] += 1
            championRoles[me.championId, default: [:]][role, default: 0] += 1
        }
        champions = overall.count
        roles = roleGames.map { RoleShare(role: $0.key, games: $0.value) }.sorted {
            $0.games != $1.games ? $0.games > $1.games : $0.role.rawValue < $1.role.rawValue
        }

        var picks = slots.map { slot, tally in
            Pick(champion: slot.champion, role: slot.role, games: tally.games, wins: tally.wins, kills: tally.kills,
                 deaths: tally.deaths, assists: tally.assists, mastery: mastery?[slot.champion],
                 meta: laneMeta(slot.champion, slot.role))
        }
        // Champions you know well but haven't played in these games.
        for (champion, info) in mastery ?? [:] where overall[champion] == nil && info.level >= Self.minMasteryLevel {
            guard let role = primaryRole(champion) else { continue }
            picks.append(Pick(champion: champion, role: role, games: 0, wins: 0, kills: 0, deaths: 0, assists: 0,
                              mastery: info, meta: laneMeta(champion, role)))
        }

        // Played champions by win rate (pulled toward your average while there are few games), then the ones
        // you only have mastery on, by points.
        func score(_ pick: Pick) -> Double { (Double(pick.wins) + average * 5) / Double(pick.games + 5) }
        func better(_ a: Pick, _ b: Pick) -> Bool {
            if (a.games > 0) != (b.games > 0) { return a.games > 0 }
            if a.games > 0, score(a) != score(b) { return score(a) > score(b) }
            if a.games != b.games { return a.games > b.games }
            if (a.mastery?.points ?? 0) != (b.mastery?.points ?? 0) { return (a.mastery?.points ?? 0) > (b.mastery?.points ?? 0) }
            return a.champion < b.champion
        }
        var grouped: [MetaPosition: [Pick]] = [:]
        for (role, list) in Dictionary(grouping: picks, by: \.role) {
            grouped[role] = Array(list.sorted(by: better).prefix(Self.perRole))
        }
        byRole = grouped

        var seen = Set<Int>()
        strongThisPatch = Array(picks.filter { Self.isStrong($0.meta) }.sorted { a, b in
            let (ta, tb) = (a.meta?.tier ?? 9, b.meta?.tier ?? 9)
            if ta != tb { return ta < tb }
            return better(a, b)
        }.filter { seen.insert($0.champion).inserted }.prefix(Self.strongLimit))

        dragDown = Array(overall.compactMap { champion, tally -> Drag? in
            guard tally.games >= Self.minDragDownGames else { return nil }
            let rate = Double(tally.wins) / Double(tally.games)
            guard rate < 0.45 || (rate < 0.5 && rate <= average - 0.10) else { return nil }
            let role = championRoles[champion]?.max { $0.value != $1.value ? $0.value < $1.value : $0.key.rawValue > $1.key.rawValue }?.key
            return Drag(champion: champion, role: role ?? primaryRole(champion), games: tally.games, wins: tally.wins, average: average)
        }.sorted { a, b in
            let (ia, ib) = (Double(a.games) * (a.average - a.winrate), Double(b.games) * (b.average - b.winrate))
            return ia != ib ? ia > ib : a.champion < b.champion
        }.prefix(Self.dragDownLimit))
    }
}
