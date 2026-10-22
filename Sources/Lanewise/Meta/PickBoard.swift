import Foundation

/// One champion on the pick board, with what each sort needs.
struct PickCandidate: Identifiable {
    let champion: Int
    /// You own it, can rent it or it's in the free rotation (true while the client hasn't said).
    let pickable: Bool
    /// OP.GG's lane meta row for the position.
    let meta: LaneMetaEntry?
    /// This champion's win rate against the enemy laner, when the matchup table has enough games for it.
    var matchupWinRate: Double?
    var matchupGames: Int?
    /// How it rounds out your teammates' picks, and why (short phrases).
    var fit: (score: Double, reasons: [String])
    /// Your own games on it (any queue on Summoner's Rift) and your mastery.
    var mine: (games: Int, winRate: Double?, mastery: MasteryInfo?)

    var id: Int { champion }
}

/// Champions worth a look for your position, in an order you choose. Reads what's already loaded: the lane meta,
/// the enemy laner's matchup table, Data Dragon's class tags, your history and mastery. It never asks OP.GG about a
/// single candidate, and nothing here writes to the client (the board only shows).
@MainActor
enum PickBoard {
    /// A finished game of yours: the champion and whether it was a win.
    struct Result: Hashable {
        let champion: Int
        let win: Bool
    }

    /// A matchup win rate needs at least this many games behind it to count (fewer would top the order on luck).
    static let minMatchupGames = 50
    /// Champions played in a position this rarely (share of their games) aren't suggestions for it.
    static let minRoleRate = 0.15

    /// Everything in the position's lane meta that you could still pick: not banned, not locked in by a teammate,
    /// not picked by the enemy. In OP.GG's order (best tier first).
    static func candidates(position: MetaPosition, monitor: GameMonitor, store: MetaStore, account: AccountStore,
                           history: [Result], matchup: LaneMatchup?) -> [PickCandidate] {
        let taken = unavailable(monitor)
        // The teammates' picks (hovered ones too), not yours: it's your slot being filled.
        let allies = monitor.champSelect.filter { !$0.isLocalPlayer }.compactMap(\.championId)
        let mode = monitor.gameMode
        var types: [Int: DamageType] = [:]
        for key in allies { if let type = store.champion(key, nil, mode, sample: .other)?.value?.damageType { types[key] = type } }
        let team = TeamComposition(champions: allies, damageTypes: types)
        let games = Dictionary(grouping: history, by: \.champion)

        return (store.laneMeta[position] ?? []).compactMap { entry in
            guard !entry.isRip, (entry.roleRate ?? 1) >= minRoleRate, !taken.contains(entry.champion),
                  DataDragon.shared.champion(entry.champion) != nil else { return nil }
            var candidate = PickCandidate(champion: entry.champion, pickable: account.isPickable(entry.champion), meta: entry,
                                          fit: team.fit(adding: entry.champion), mine: (0, nil, account.mastery?[entry.champion]))
            // The table is the enemy laner's record against everyone, so a candidate's rate is the other way round.
            if let versus = matchup?.counters[entry.champion], let play = versus.play, play >= minMatchupGames,
               let rate = OPStat.rate(win: versus.win, play: play) {
                candidate.matchupWinRate = 1 - rate
                candidate.matchupGames = play
            }
            let record = games[entry.champion] ?? []
            if !record.isEmpty {
                candidate.mine.games = record.count
                candidate.mine.winRate = Double(record.filter(\.win).count) / Double(record.count)
            }
            return candidate
        }
    }

    /// The candidates in the order of `sort`. Ties, and candidates without the sort's data, keep OP.GG's order.
    static func sorted(_ candidates: [PickCandidate], by sort: PickBoardSort) -> [PickCandidate] {
        let indexed = Array(candidates.enumerated())
        func order(_ before: (PickCandidate, PickCandidate) -> Bool?) -> [PickCandidate] {
            indexed.sorted { lhs, rhs in before(lhs.element, rhs.element) ?? (lhs.offset < rhs.offset) }.map(\.element)
        }
        switch sort {
        case .meta:
            return candidates
        case .matchup:
            return order { a, b in
                switch (a.matchupWinRate, b.matchupWinRate) {
                case let (x?, y?): x == y ? nil : x > y
                case (_?, nil): true
                case (nil, _?): false
                case (nil, nil): nil
                }
            }
        case .teamFit:
            return order { a, b in a.fit.score == b.fit.score ? nil : a.fit.score > b.fit.score }
        case .mine:
            return order { a, b in
                if a.mine.games != b.mine.games { return a.mine.games > b.mine.games }
                let (x, y) = (a.mine.mastery?.points ?? 0, b.mine.mastery?.points ?? 0)
                return x == y ? nil : x > y
            }
        }
    }

    /// Banned, locked in by a teammate, or picked by the enemy.
    static func unavailable(_ monitor: GameMonitor) -> Set<Int> {
        let locked = monitor.champSelect.filter { $0.isPickLocked && !$0.isLocalPlayer }.compactMap(\.championId)
        return monitor.bannedChampions.union(locked).union(monitor.enemyChampSelect.compactMap(\.championId))
    }

    /// Any one champion for the matchup table's other side. The guide is asked about the enemy laner against it, and
    /// answers with the enemy's record against the whole role: one call, whichever candidate you hover. It's the
    /// first champion in the position's lane meta (not the enemy), so it doesn't change when you hover.
    static func anchorOpponent(position: MetaPosition, enemy: Int, store: MetaStore) -> Int? {
        store.laneMeta[position]?.first { $0.champion != enemy }?.champion
    }

    /// Your recent games: the full match history when it's loaded, else the profile's last 20.
    static func history(_ monitor: GameMonitor) -> [Result] {
        func onRift(_ map: Int?) -> Bool { map == nil || map == 11 }
        let loaded = MatchHistoryStore.shared.games
        if !loaded.isEmpty {
            return loaded.filter { !$0.isRemake && onRift($0.mapId) }.map { Result(champion: $0.me.championId, win: $0.me.win) }
        }
        guard let puuid = monitor.me?.puuid, case .loaded(let profile)? = monitor.profiles[puuid] else { return [] }
        return profile.matches.filter { !$0.isRemake && onRift($0.mapId) }.map { Result(champion: $0.championId, win: $0.win) }
    }
}
