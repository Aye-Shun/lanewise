import Foundation

/// Player Lookup without League running: a player's profile, recent games and game details from OP.GG, shaped like
/// what the League client gives (`PlayerProfile`, `HistoryGame`, `GameDetail`) so the same screens show them.
/// Called when you type a Riot ID and press Look Up. The players of your game are looked up only for their season
/// record (`seasonRecords`), and only with Season win rates from OP.GG turned on, which it isn't unless you say so.
/// Answers are kept in memory for five minutes and never written to disk (`OPGGCachePolicy.memory`).
@MainActor
enum OPGGLookup {
    /// A profile, and the player's pro alias when OP.GG lists one (public esports handles only).
    struct Profile {
        let profile: PlayerProfile
        let proName: String?
    }

    /// What OP.GG needs to open one game again: its opaque string id, the time it was created and the region.
    /// The lookup's `MatchHistoryStore` keeps them (by the Int id the app uses for the game), so they go with it.
    struct GameRef {
        let id: String
        let createdAt: String
        let region: String
        let riotID: String
    }

    private static let keepFor: TimeInterval = 300

    // MARK: - Calls

    static func profile(gameName: String, tagLine: String, region: String) async throws -> Profile {
        let data = try await OPGGClient.shared.call(
            tool: "lol_get_summoner_profile",
            arguments: ["game_name": .string(gameName), "tag_line": .string(tagLine), "region": .string(region)],
            fields: [
                "data.summoner.{puuid,game_name,tagline,level,profile_image_url}",
                "data.summoner.player.{nickname}",
                "data.summoner.league_stats[].{game_type,win,lose,tier_info.{tier,division,lp}}",
            ],
            cache: .memory(keepFor)
        )
        guard let summoner = try decoder.decode(ProfileResponse.self, from: data).data?.summoner else {
            throw OPGGClient.OPGGError.badResponse
        }
        guard let name = summoner.gameName, !name.isEmpty else { throw OPGGClient.OPGGError.notFound("Summoner not found") }

        let lcu = LCUSummoner(puuid: summoner.puuid, gameName: name, tagLine: summoner.tagline,
                              summonerLevel: summoner.level, profileIconId: iconID(summoner.profileImageUrl))
        let profile = PlayerProfile(puuid: summoner.puuid ?? "", summoner: lcu, solo: rank(summoner, "SOLORANKED"), flex: rank(summoner, "FLEXRANKED"),
                                    matches: [], mastery: nil)
        let alias = summoner.player?.nickname.flatMap { $0.isEmpty ? nil : $0 }
        return Profile(profile: profile, proName: alias)
    }

    /// A player's Solo and Flex records as OP.GG has them: wins and losses, which the League client gives for your own
    /// account only. Asks for nothing else about the player.
    static func seasonRecords(gameName: String, tagLine: String, region: String) async throws -> (solo: RankInfo?, flex: RankInfo?) {
        let data = try await OPGGClient.shared.call(
            tool: "lol_get_summoner_profile",
            arguments: ["game_name": .string(gameName), "tag_line": .string(tagLine), "region": .string(region)],
            fields: ["data.summoner.league_stats[].{game_type,win,lose,tier_info.{tier,division,lp}}"],
            cache: .memory(keepFor)
        )
        guard let summoner = try decoder.decode(ProfileResponse.self, from: data).data?.summoner else {
            throw OPGGClient.OPGGError.badResponse
        }
        return (rank(summoner, "SOLORANKED"), rank(summoner, "FLEXRANKED"))
    }

    private static func rank(_ summoner: ProfileResponse.Summoner, _ queue: String) -> RankInfo? {
        guard let stat = (summoner.leagueStats ?? []).compactMap(\.value).first(where: { $0.gameType == queue }),
              let tier = stat.tierInfo?.tier, !tier.isEmpty else { return nil }
        let tierName = tier.uppercased()
        let apex = ["MASTER", "GRANDMASTER", "CHALLENGER"].contains(tierName)
        return RankInfo(tier: tierName, division: apex ? "NA" : RankInfo.roman(stat.tierInfo?.division),
                        leaguePoints: stat.tierInfo?.lp ?? 0, wins: stat.win ?? 0, losses: stat.lose ?? 0)
    }

    /// The newest games, 5 to 20 of them, newest first, and what opens each one again.
    static func matches(gameName: String, tagLine: String, region: String, limit: Int = 20) async throws -> (games: [HistoryGame], references: [Int: GameRef]) {
        let data = try await OPGGClient.shared.call(
            tool: "lol_list_summoner_matches",
            arguments: ["game_name": .string(gameName), "tag_line": .string(tagLine), "region": .string(region),
                        "limit": .int(min(max(limit, 5), 20))],
            fields: [
                "data.game_history[].{id,created_at,game_length_second,game_map,game_type}",
                "data.game_history[].participants[].{champion_id,items[],position,spells[],team_key}",
                "data.game_history[].participants[].rune.{primary_page_id,primary_rune_id,secondary_page_id}",
                "data.game_history[].participants[].stats.{assist,champion_level,death,gold_earned,kill,minion_kill,neutral_minion_kill,result,total_damage_dealt_to_champions}",
                "data.game_history[].participants[].summoner.{game_name,tagline,puuid}",
            ],
            cache: .memory(keepFor)
        )
        guard let history = try decoder.decode(MatchesResponse.self, from: data).data?.gameHistory else {
            throw OPGGClient.OPGGError.badResponse
        }
        let riotID = "\(gameName)#\(tagLine)"
        var references: [Int: GameRef] = [:]
        let games = history.compactMap(\.value).compactMap { entry -> HistoryGame? in
            guard let id = entry.id, let created = entry.createdAt.flatMap(date), let seconds = entry.gameLengthSecond else { return nil }
            let participants = (entry.participants ?? []).compactMap(\.value)
            let mine = participants.first { isPlayer($0, gameName: gameName, tagLine: tagLine) } ?? participants.first
            guard let mine, let me = player(mine, index: 1) else { return nil }
            let gameId = stableID(id)
            references[gameId] = GameRef(id: id, createdAt: entry.createdAt ?? "", region: region, riotID: riotID)
            let type = entry.gameType ?? ""
            // OP.GG's created_at is when the game ended; the app's createdAt is the start.
            return HistoryGame(gameId: gameId, createdAt: created.addingTimeInterval(-Double(seconds)), durationSeconds: seconds, queueId: queue(type), mapId: map(entry.gameMap),
                               gameMode: type.isEmpty ? nil : type, me: me, endedInRemake: isRemake(mine.stats?.result))
        }
        return (games.sorted { $0.createdAt > $1.createdAt }, references)
    }

    /// All ten players of one game from the list.
    static func gameDetail(_ reference: GameRef) async throws -> GameDetail {
        try await gameDetail(id: reference.id, createdAt: reference.createdAt, region: reference.region, focus: reference.riotID)
    }

    /// `focus` is the Riot ID of the player whose game it is, so OP.GG can say which row is theirs.
    static func gameDetail(id: String, createdAt: String, region: String, focus: String? = nil) async throws -> GameDetail {
        var arguments: [String: OPArg] = ["game_id": .string(id), "created_at": .string(createdAt), "region": .string(region)]
        if let focus { arguments["focus_riot_id"] = .string(focus) }
        let data = try await OPGGClient.shared.call(
            tool: "lol_get_summoner_game_detail",
            arguments: arguments,
            fields: [
                "data.game_detail.teams[].participants[].{champion_id,is_target,items[],position,spells[],team_key}",
                "data.game_detail.teams[].participants[].rune.{primary_page_id,primary_rune_id,secondary_page_id}",
                "data.game_detail.teams[].participants[].stats.{assist,champion_level,death,gold_earned,kill,minion_kill,neutral_minion_kill,result,total_damage_dealt_to_champions}",
                "data.game_detail.teams[].participants[].summoner.{game_name,tagline,puuid}",
            ],
            cache: .memory(keepFor)
        )
        guard let teams = try decoder.decode(DetailResponse.self, from: data).data?.gameDetail?.teams else {
            throw OPGGClient.OPGGError.badResponse
        }
        let participants = teams.compactMap(\.value).flatMap { ($0.participants ?? []).compactMap(\.value) }
        let players = participants.enumerated().compactMap { player($0.element, index: $0.offset + 1) }
        guard !players.isEmpty else { throw OPGGClient.OPGGError.badResponse }
        return GameDetail(players: players)
    }

    // MARK: - Messages

    /// A sentence for a failed call, for the screen.
    static func message(for error: Error) -> String {
        // Anything the network layer reports (no connection, DNS, a blocked socket) means OP.GG can't be reached.
        let failure = error as NSError
        if failure.domain == NSURLErrorDomain || failure.domain == NSPOSIXErrorDomain {
            return failure.code == NSURLErrorTimedOut
                ? "OP.GG took too long to answer. Try again in a moment."
                : "Can't reach OP.GG. Check your internet connection and try again."
        }
        if case OPGGClient.OPGGError.invalidArguments = error {
            return "OP.GG didn't accept that name, tag or region. Check them and try again."
        }
        if error is DecodingError { return OPGGClient.OPGGError.badResponse.localizedDescription + ". Try again in a moment." }
        return error.localizedDescription
    }

    // MARK: - Mapping

    /// A stable positive id for OP.GG's opaque string id (FNV-1a, 63 bits), since the app keys games on Int.
    nonisolated static func stableID(_ text: String) -> Int {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return Int(hash & 0x7FFF_FFFF_FFFF_FFFF)
    }

    /// 6 from ".../profileIcon6.jpg".
    private static func iconID(_ url: String?) -> Int? {
        guard let url, let range = url.range(of: #"profileIcon(\d+)"#, options: .regularExpression) else { return nil }
        return Int(url[range].dropFirst("profileIcon".count))
    }

    private static func queue(_ type: String) -> Int? {
        switch type.uppercased() {
        case "SOLORANKED": 420
        case "FLEXRANKED": 440
        case "NORMAL": 400
        case "ARAM": 450
        case "ARENA": 1700
        default: nil
        }
    }

    private static func map(_ name: String?) -> Int? {
        switch name?.uppercased() {
        case "SUMMONERS_RIFT": 11
        case "HOWLING_ABYSS": 12
        case "ARENA", "ARENA_MAP_1", "CHERRY": 30
        default: nil
        }
    }

    /// A game nobody won. OP.GG's result for a remake is "UNKNOWN" (seen on games of a minute or two); "REMAKE" is
    /// kept in case it names one outright.
    private static func isRemake(_ result: String?) -> Bool {
        ["UNKNOWN", "REMAKE"].contains(result?.uppercased() ?? "")
    }

    /// OP.GG's role names as the client's (TOP, JUNGLE, MIDDLE, BOTTOM, UTILITY).
    private static func position(_ name: String?) -> String? {
        switch name?.uppercased() {
        case "TOP": "TOP"
        case "JUNGLE": "JUNGLE"
        case "MID", "MIDDLE": "MIDDLE"
        case "ADC", "BOT", "BOTTOM": "BOTTOM"
        case "SUPPORT", "UTILITY": "UTILITY"
        default: nil
        }
    }

    private static let dateParser: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let fractionalDateParser: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static func date(_ text: String) -> Date? {
        dateParser.date(from: text) ?? fractionalDateParser.date(from: text)
    }

    private static func isPlayer(_ participant: Participant, gameName: String, tagLine: String) -> Bool {
        participant.summoner?.gameName?.caseInsensitiveCompare(gameName) == .orderedSame
            && participant.summoner?.tagline?.caseInsensitiveCompare(tagLine) == .orderedSame
    }

    /// One player's line. OP.GG has no vision score, so `vision` is 0 (the screens leave it out for these games), and
    /// its item list has up to six entries and no trinket, so it is padded to the seven slots the app expects.
    private static func player(_ participant: Participant, index: Int) -> HistoryPlayer? {
        guard let champion = participant.championId, let stats = participant.stats else { return nil }
        let name = participant.summoner?.gameName.flatMap { $0.isEmpty ? nil : $0 }
            .map { name in participant.summoner?.tagline.map { "\(name)#\($0)" } ?? name }
        let items = Array((participant.items ?? []).compactMap { $0 }.prefix(7))
        return HistoryPlayer(
            id: index, puuid: participant.summoner?.puuid, name: name, championId: champion,
            teamId: participant.teamKey?.uppercased() == "RED" ? 200 : 100,
            win: stats.result?.uppercased() == "WIN",
            kills: stats.kill ?? 0, deaths: stats.death ?? 0, assists: stats.assist ?? 0,
            cs: (stats.minionKill ?? 0) + (stats.neutralMinionKill ?? 0),
            gold: stats.goldEarned ?? 0, damage: stats.totalDamageDealtToChampions ?? 0, vision: 0,
            level: stats.championLevel ?? 0, items: items + Array(repeating: 0, count: 7 - items.count),
            spells: (participant.spells ?? []).compactMap { $0 }, keystone: participant.rune?.primaryRuneId, secondaryStyle: participant.rune?.secondaryPageId,
            position: position(participant.position)
        )
    }

    // MARK: - Response shapes

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private struct ProfileResponse: Decodable {
        var data: Payload?

        struct Payload: Decodable {
            var summoner: Summoner?
        }

        struct Summoner: Decodable {
            var puuid: String?
            var gameName: String?
            var tagline: String?
            var level: Int?
            var profileImageUrl: String?
            var player: Player?
            var leagueStats: [Lossy<LeagueStat>]?
        }

        struct Player: Decodable {
            var nickname: String?
        }

        struct LeagueStat: Decodable {
            var gameType: String?
            var win: Int?
            var lose: Int?
            var tierInfo: TierInfo?
        }

        struct TierInfo: Decodable {
            var tier: String?
            var division: Int?
            var lp: Int?
        }
    }

    private struct Participant: Decodable {
        var summoner: SummonerRef?
        var championId: Int?
        var teamKey: String?
        var position: String?
        var items: [Int?]?
        var spells: [Int?]?
        var rune: Rune?
        var stats: Stats?
        var isTarget: Bool?

        struct SummonerRef: Decodable {
            var puuid: String?
            var gameName: String?
            var tagline: String?
        }

        struct Rune: Decodable {
            var primaryPageId: Int?
            var primaryRuneId: Int?
            var secondaryPageId: Int?
        }

        struct Stats: Decodable {
            var championLevel: Int?
            var totalDamageDealtToChampions: Int?
            var kill: Int?
            var death: Int?
            var assist: Int?
            var minionKill: Int?
            var neutralMinionKill: Int?
            var goldEarned: Int?
            var result: String?
        }
    }

    private struct MatchesResponse: Decodable {
        var data: Payload?

        struct Payload: Decodable {
            var gameHistory: [Lossy<Entry>]?
        }

        struct Entry: Decodable {
            var id: String?
            var createdAt: String?
            var gameMap: String?
            var gameType: String?
            var gameLengthSecond: Int?
            var participants: [Lossy<Participant>]?
        }
    }

    private struct DetailResponse: Decodable {
        var data: Payload?

        struct Payload: Decodable {
            var gameDetail: Detail?
        }

        struct Detail: Decodable {
            var teams: [Lossy<Team>]?
        }

        struct Team: Decodable {
            var participants: [Lossy<Participant>]?
        }
    }
}
