import Foundation

struct MatchSummary: Hashable {
    let gameId: Int
    let teamId: Int
    let championId: Int
    let win: Bool
    let kills: Int
    let deaths: Int
    let assists: Int
    let cs: Int
    let durationSeconds: Int
    let queueId: Int?
    let mapId: Int?
    let createdAt: Date
    let endedInRemake: Bool

    var isRemake: Bool { endedInRemake || durationSeconds < 300 }
}

struct RankInfo: Hashable {
    let tier: String       // "GOLD", "MASTER", ...
    let division: String   // "II", or "NA" for apex tiers
    let leaguePoints: Int
    let wins: Int
    let losses: Int

    var isRanked: Bool { !["", "NONE", "UNRANKED"].contains(tier) }
    /// The League client gives another player's ranked wins but not their losses (it sends 0), so a record with wins
    /// and no losses is one whose losses aren't known: it has no win rate. (Your own account, and OP.GG, give both.)
    var lossesKnown: Bool { losses > 0 || wins == 0 }
    var games: Int { wins + losses }
    var winrate: Double? { lossesKnown && games > 0 ? Double(wins) / Double(games) : nil }

    /// This rank with OP.GG's wins and losses, for a player whose losses the League client doesn't give. nil when
    /// OP.GG's record can't be this season's (more wins than the client counts: it is last season's, not yet
    /// refreshed), is too far behind to say much (fewer than half the client's wins), or has no losses either.
    func withSeasonRecord(from opgg: RankInfo) -> RankInfo? {
        guard !lossesKnown, opgg.losses > 0, opgg.wins <= wins, opgg.wins * 2 >= wins else { return nil }
        return RankInfo(tier: tier, division: division, leaguePoints: leaguePoints, wins: opgg.wins, losses: opgg.losses)
    }

    private var isApex: Bool { ["MASTER", "GRANDMASTER", "CHALLENGER"].contains(tier) }

    /// 1...4 as I...IV (OP.GG numbers divisions).
    static func roman(_ division: Int?) -> String {
        [1: "I", 2: "II", 3: "III", 4: "IV"][division ?? 0] ?? ""
    }

    var title: String {
        let name = tier.capitalized
        return isApex || division.isEmpty || division == "NA" ? name : "\(name) \(division)"
    }

    /// Compact form for the overlay, e.g. "G2", "E4", "GM".
    var shortTitle: String {
        let letters = ["IRON": "I", "BRONZE": "B", "SILVER": "S", "GOLD": "G", "PLATINUM": "P",
                       "EMERALD": "E", "DIAMOND": "D", "MASTER": "M", "GRANDMASTER": "GM", "CHALLENGER": "C"]
        let numbers = ["I": "1", "II": "2", "III": "3", "IV": "4"]
        let letter = letters[tier] ?? "?"
        return isApex ? letter : letter + (numbers[division] ?? "")
    }
}

struct MasteryInfo: Hashable {
    let level: Int
    let points: Int
}

struct PlayerProfile {
    let puuid: String
    let summoner: LCUSummoner?
    var solo: RankInfo?
    var flex: RankInfo?
    /// Most recent first.
    var matches: [MatchSummary]
    /// nil when the client didn't expose mastery for this player.
    let mastery: [Int: MasteryInfo]?
    /// False when the request for the match history failed: `matches` is empty then because nothing is known, not
    /// because the player has no games.
    var historyLoaded = true
    /// False when the request for the ranks failed: `solo` and `flex` are nil then because nothing is known, not
    /// because the player is unranked.
    var rankLoaded = true
    /// The season's wins and losses are OP.GG's (the League client gives nobody else's losses). Only with Season win
    /// rates from OP.GG turned on.
    var seasonFromOPGG = false

    /// Nothing of it is still to be asked for again.
    var isComplete: Bool { historyLoaded && rankLoaded }

    /// The same profile with a match history that arrived later.
    func withHistory(_ matches: [MatchSummary]) -> PlayerProfile {
        var copy = self
        copy.matches = matches
        copy.historyLoaded = true
        return copy
    }

    /// The same profile with ranks that arrived later.
    func withRanks(solo: RankInfo?, flex: RankInfo?) -> PlayerProfile {
        var copy = self
        copy.solo = solo
        copy.flex = flex
        copy.rankLoaded = true
        copy.seasonFromOPGG = false
        return copy
    }

    var riotID: String? { summoner?.riotID }
    var level: Int? { summoner?.summonerLevel }
}

/// What loading the players of a game took, for the diagnostics log: counts only.
struct ProfileLoadTally: Equatable {
    var asked = 0
    var failed = 0
    /// The rank came on a later try, or never.
    var rankLate = 0
    var rankMissing = 0
    var historyLate = 0
    var historyMissing = 0
    /// Other players with ranked Solo wins, and how many of those records came with losses.
    var othersRanked = 0
    var othersWithLosses = 0
    /// nil when your own record wasn't among them, or has no wins.
    var ownLossesReported: Bool?

    /// One player: the profile as it first came and as it ended up (both as the client gave them).
    mutating func add(first: PlayerProfile?, last: PlayerProfile?, isMe: Bool) {
        asked += 1
        guard let first, let last else {
            failed += 1
            return
        }
        if !first.rankLoaded { if last.rankLoaded { rankLate += 1 } else { rankMissing += 1 } }
        if !first.historyLoaded { if last.historyLoaded { historyLate += 1 } else { historyMissing += 1 } }
        guard let solo = last.solo, solo.isRanked, solo.wins > 0 else { return }
        if isMe {
            ownLossesReported = solo.losses > 0
        } else {
            othersRanked += 1
            if solo.losses > 0 { othersWithLosses += 1 }
        }
    }

    var summary: String {
        ["Players' profiles: \(asked) asked, \(failed) failed",
         "rank late for \(rankLate), missing for \(rankMissing)",
         "match history late for \(historyLate), missing for \(historyMissing)",
         "ranked losses given for \(othersWithLosses) of \(othersRanked) other ranked players"
            + (ownLossesReported.map { ", for you: \($0 ? "yes" : "no")" } ?? "")]
            .joined(separator: "; ")
    }
}

/// What asking OP.GG for the season records of a game's players came to, for the diagnostics log.
struct SeasonLookupTally: Equatable {
    var asked = 0
    var used = 0
    /// OP.GG answered, but with no record that can be this season's.
    var notUsable = 0
    var failed = 0

    var summary: String {
        "OP.GG season records: \(asked) asked, \(used) used, \(notUsable) not usable, \(failed) failed"
    }
}

struct StatLine {
    var games = 0
    var wins = 0
    var kills = 0
    var deaths = 0
    var assists = 0

    init(_ matches: [MatchSummary]) {
        for match in matches {
            games += 1
            wins += match.win ? 1 : 0
            kills += match.kills
            deaths += match.deaths
            assists += match.assists
        }
    }

    var losses: Int { games - wins }
    var winrate: Double? { games > 0 ? Double(wins) / Double(games) : nil }
    var kda: Double? { games > 0 ? Double(kills + assists) / Double(max(deaths, 1)) : nil }
}

struct PlayerTag: Identifiable, Hashable {
    enum Tone { case good, bad, warning, info }

    let text: String
    let symbol: String
    let tone: Tone

    var id: String { text }
}

/// Everything shown on a player card, derived from a cached profile plus the
/// champion they're on right now (which can change during champ select).
struct PlayerInsight {
    let profile: PlayerProfile
    let championId: Int?
    let matches: [MatchSummary]
    let recent: StatLine
    let onChampion: StatLine
    let mastery: MasteryInfo?
    /// Positive = consecutive wins, negative = consecutive losses.
    let streak: Int
    /// Most-played champions in recent games: (champion, games, wins).
    let championPool: [(champion: Int, games: Int, wins: Int)]

    init(profile: PlayerProfile, championId: Int?, mapId: Int?) {
        self.profile = profile
        self.championId = championId

        // Same map only (don't let ARAM games skew Summoner's Rift stats), no remakes.
        let relevant = profile.matches.filter { match in
            !match.isRemake && (mapId == nil || match.mapId == nil || match.mapId == mapId)
        }
        matches = relevant
        recent = StatLine(relevant)
        onChampion = StatLine(relevant.filter { $0.championId == championId })
        mastery = championId.flatMap { profile.mastery?[$0] }

        var streak = 0
        if let first = relevant.first {
            for match in relevant {
                guard match.win == first.win else { break }
                streak += 1
            }
            if !first.win { streak = -streak }
        }
        self.streak = streak

        championPool = Dictionary(grouping: relevant, by: \.championId)
            .map { (champion: $0.key, games: $0.value.count, wins: $0.value.filter(\.win).count) }
            .sorted { $0.games > $1.games }
            .prefix(3)
            .map { $0 }
    }

    var tags: [PlayerTag] {
        var tags: [PlayerTag] = []

        if streak >= 3 {
            tags.append(PlayerTag(text: "\(streak) win streak", symbol: "flame.fill", tone: .good))
        } else if streak <= -3 {
            tags.append(PlayerTag(text: "\(-streak) loss streak", symbol: "snowflake", tone: .bad))
        }

        if championId != nil {
            if let mastery {
                if mastery.points >= 250_000 {
                    tags.append(PlayerTag(text: "Champion veteran", symbol: "crown.fill", tone: .good))
                } else if mastery.points < 1_500 {
                    tags.append(PlayerTag(text: "First time", symbol: "exclamationmark.triangle.fill", tone: .bad))
                }
            } else if profile.mastery != nil {
                // Mastery list loaded but this champion isn't in it: never played.
                tags.append(PlayerTag(text: "First time", symbol: "exclamationmark.triangle.fill", tone: .bad))
            } else if recent.games >= 10 && onChampion.games == 0 {
                tags.append(PlayerTag(text: "Off-champion", symbol: "questionmark.circle", tone: .warning))
            }

            if onChampion.games >= 6 && onChampion.games * 2 >= recent.games {
                tags.append(PlayerTag(text: "One-trick", symbol: "target", tone: .info))
            }
            if onChampion.games >= 5, let wr = onChampion.winrate, wr >= 0.65 {
                tags.append(PlayerTag(text: "Strong on champ", symbol: "bolt.fill", tone: .good))
            }
        }

        if recent.games >= 5, let kda = recent.kda, kda >= 4 {
            tags.append(PlayerTag(text: "High KDA", symbol: "scope", tone: .good))
        }

        if let level = profile.level, level < 60, let solo = profile.solo {
            // The season's record where it is known; for anyone else the client hides the losses, so their recent
            // games stand in.
            let games = solo.lossesKnown ? solo.games : recent.games
            let rate = solo.lossesKnown ? solo.winrate : recent.winrate
            if games >= 15, let rate, rate >= 0.65 {
                tags.append(PlayerTag(text: "Possible smurf", symbol: "eye.trianglebadge.exclamationmark", tone: .warning))
            }
        }

        if let last = profile.matches.first, last.createdAt < Date().addingTimeInterval(-30 * 86_400) {
            tags.append(PlayerTag(text: "Returning player", symbol: "clock.arrow.circlepath", tone: .info))
        }
        return tags
    }
}
