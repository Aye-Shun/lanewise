import Foundation

/// How you do with the players you queue with, from your own recent games. Pure: built from the games
/// and the ten-player details that have been read so far.
struct DuoReport {
    struct Partner: Identifiable, Hashable {
        let puuid: String
        /// Riot ID as of their latest game with you.
        let name: String?
        let isFriend: Bool
        let games, wins: Int
        /// Your own numbers in those games.
        let kills, deaths, assists: Int
        /// Their champions in those games, most played first.
        let champions: [Int]

        var id: String { puuid }
        var winrate: Double { Double(wins) / Double(max(games, 1)) }
        var kda: Double { Double(kills + assists) / Double(max(deaths, 1)) }
    }

    /// Games with details read, which the numbers cover.
    let games: Int
    let wins: Int
    let partners: [Partner]

    var winrate: Double? { games > 0 ? Double(wins) / Double(games) : nil }

    /// The newest games looked at, and the fewest together before a stranger counts as a partner.
    static let maxGames = 40
    static let minGamesTogether = 2
    static let limit = 5

    /// Games worth reading: not a remake, and not Arena (its teams aren't two sides of five).
    static func eligible(_ game: HistoryGame) -> Bool {
        !game.isRemake && game.mapId != 30 && ![1700, 1710].contains(game.queueId ?? -1)
    }

    /// A partner is a teammate on your friends list (when it's known), or anyone on your team in at least
    /// `minGamesTogether` of the games. `games` is newest first.
    init(games history: [HistoryGame], details: [Int: MetaLoad<GameDetail>], friends: Set<String>?) {
        struct Tally {
            var name: String?
            var games = 0, wins = 0, kills = 0, deaths = 0, assists = 0
            var champions: [Int: Int] = [:]
        }
        var tallies: [String: Tally] = [:]
        var read = 0
        var won = 0
        for game in history.filter(Self.eligible).prefix(Self.maxGames) {
            guard case .loaded(let detail)? = details[game.gameId] else { continue }
            let me = game.me
            read += 1
            won += me.win ? 1 : 0
            for mate in detail.players where mate.teamId == me.teamId && mate.puuid != me.puuid {
                guard let puuid = mate.puuid, !puuid.isEmpty else { continue }
                var tally = tallies[puuid] ?? Tally()
                if tally.name == nil { tally.name = mate.name }  // newest game first
                tally.games += 1
                tally.wins += me.win ? 1 : 0
                tally.kills += me.kills
                tally.deaths += me.deaths
                tally.assists += me.assists
                tally.champions[mate.championId, default: 0] += 1
                tallies[puuid] = tally
            }
        }
        games = read
        wins = won
        partners = Array(tallies.compactMap { puuid, tally -> Partner? in
            let isFriend = friends?.contains(puuid) == true
            guard isFriend || tally.games >= Self.minGamesTogether else { return nil }
            return Partner(
                puuid: puuid, name: tally.name, isFriend: isFriend, games: tally.games, wins: tally.wins,
                kills: tally.kills, deaths: tally.deaths, assists: tally.assists,
                champions: tally.champions.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
            )
        }.sorted {
            $0.games != $1.games ? $0.games > $1.games : ($0.isFriend != $1.isFriend ? $0.isFriend : $0.puuid < $1.puuid)
        }.prefix(Self.limit))
    }
}
