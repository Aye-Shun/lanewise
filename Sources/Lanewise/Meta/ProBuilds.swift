import Foundation
import Observation

/// One recent ranked game of a top player on a champion: the result, the keystone and rune trees, and the items
/// they finished with. Public ladder data (OP.GG's leaderboard for the champion), not anyone from your champ select.
struct ProBuild: Identifiable, Hashable {
    /// OP.GG's game id.
    let id: String
    let player: String
    let tag: String
    /// The esports alias OP.GG lists for the account, when it has one.
    let proName: String?
    /// "Master 721 LP", "Diamond I · 75 LP".
    let tier: String?
    let champion: Int
    let win: Bool
    let kills: Int
    let deaths: Int
    let assists: Int
    let cs: Int
    let seconds: Int
    let date: Date?
    let keystone: Int?
    let primaryTree: Int?
    let secondaryTree: Int?
    /// The items at the end of the game, as OP.GG lists them (no trinket).
    let items: [Int]

    /// The page to write: the common page with this game's keystone, when both trees are this game's. OP.GG lists a
    /// game's keystone and trees but not its other runes, and the client needs all nine, so a game whose trees differ
    /// from the common page's has no page to write (nothing is guessed).
    func runePage(common: OPRunePage?) -> OPRunePage? {
        guard let common, common.isComplete, let keystone, let primaryTree, let secondaryTree,
              common.primaryPageId == primaryTree, common.secondaryPageId == secondaryTree,
              var primary = common.primaryRuneIds, !primary.isEmpty else { return nil }
        primary[0] = keystone
        var page = common
        page.primaryRuneIds = primary
        return page
    }

    /// Item set blocks: what they ended the game with (components included), boots apart. Potions and other consumables are left out.
    @MainActor
    var itemBlocks: [(String, [Int])] {
        let kept = items.filter { DataDragon.shared.item($0)?.tags.contains("Consumable") != true }
        let boots = kept.filter { DataDragon.shared.item($0)?.tags.contains("Boots") == true }
        return [("End-of-game items", kept.filter { !boots.contains($0) }), ("Boots", boots)]
    }
}

/// Top players' recent builds on a champion, from OP.GG: the champion's leaderboard in a region (one call), then each of
/// the first few players' recent games (one call each). Loaded only when the section is opened, cached for 6 hours.
@Observable @MainActor
final class ProBuildsStore {
    static let shared = ProBuildsStore()

    private(set) var loads: [String: MetaLoad<[ProBuild]>] = [:]
    private var loadedAt: [String: Date] = [:]
    private var failedAt: [String: Date] = [:]
    private static let maxAge: TimeInterval = 6 * 3600
    private static let retryAfter: TimeInterval = 120
    /// Players looked at: the leaderboard call plus this many match calls is the most one champion costs.
    static let playerCount = 5
    /// A game needs this many finished items (2,000 gold or more, boots apart) to count as a build.
    static let minFinished = 3

    private static let leaderboardFields = [
        "leaderboard[].rank",
        "leaderboard[].summoner.{game_name,tagline,player}",
        "leaderboard[].summoner.league_stats[].game_type",
        "leaderboard[].summoner.league_stats[].tier_info.{tier,division,lp}",
    ]

    private static let matchFields = [
        "data.game_history[].{id,created_at,game_type,game_length_second}",
        "data.game_history[].participants[].{champion_id,position,items[]}",
        "data.game_history[].participants[].summoner.{game_name,tagline}",
        "data.game_history[].participants[].rune.{primary_page_id,primary_rune_id,secondary_page_id}",
        "data.game_history[].participants[].stats.{kill,death,assist,minion_kill,neutral_minion_kill,result}",
    ]

    /// The item set written by "Use these items": its own uid, so it sits beside the common build's set.
    static let itemSetUID = "lanewise-pro"

    /// The preview's sample players are kept apart from real ones, so they can't outlive the preview.
    static func key(_ champion: Int, _ region: String) -> String {
        "\(champion)|\(region)|\(GameMonitor.shared.status == .demo ? "demo" : "live")"
    }

    func builds(_ champion: Int?, region: String) -> MetaLoad<[ProBuild]>? {
        champion.flatMap { loads[Self.key($0, region)] }
    }

    func ensure(_ champion: Int?, region: String) async {
        guard let champion, let info = DataDragon.shared.champion(champion) else { return }
        let key = Self.key(champion, region)
        // The preview shows sample players (no request, nobody's real account).
        if GameMonitor.shared.status == .demo {
            loads[key] = .loaded(DemoData.proBuilds(champion: champion))
            return
        }
        let stale = loadedAt[key].map { Date().timeIntervalSince($0) > Self.maxAge } ?? false
        var retry = false
        if case .failed? = loads[key] { retry = failedAt[key].map { Date().timeIntervalSince($0) > Self.retryAfter } ?? true }
        guard loads[key] == nil || stale || retry else { return }

        loads[key] = .loading
        do {
            let board = try await OPGGClient.shared.call(
                tool: "lol_list_champion_leaderboard", arguments: ["region": .string(region), "champion": .string(info.opggName)],
                fields: Self.leaderboardFields
            )
            let players = Array(Self.parseLeaderboard(board).prefix(Self.playerCount))
            guard !players.isEmpty else { throw OPGGClient.OPGGError.badResponse }

            // One call per player, side by side; a player whose games don't load is left out.
            let fields = Self.matchFields
            var games: [(Int, Data)] = []
            await withTaskGroup(of: (Int, Data?).self) { group in
                for (index, player) in players.enumerated() {
                    group.addTask {
                        let data = try? await OPGGClient.shared.call(
                            tool: "lol_list_summoner_matches",
                            arguments: ["game_name": .string(player.name), "tag_line": .string(player.tag),
                                        "region": .string(region), "limit": .int(20)],
                            fields: fields
                        )
                        return (index, data)
                    }
                }
                for await (index, data) in group { if let data { games.append((index, data)) } }
            }
            let found = games.sorted { $0.0 < $1.0 }.compactMap { Self.parseBuild($0.1, champion: champion, player: players[$0.0]) }
            try Task.checkCancellation()
            loads[key] = .loaded(found)
            loadedAt[key] = Date()
            failedAt[key] = nil
        } catch is CancellationError {
            loads[key] = nil
        } catch {
            loads[key] = .failed(error.localizedDescription)
            failedAt[key] = Date()
        }
    }

    // MARK: - Parsing

    /// A leaderboard row: the account and what OP.GG lists for it.
    struct Player {
        let name: String
        let tag: String
        let proName: String?
        let tier: String?
    }

    /// Master and above first (the ladder is by games on the champion, so Diamond players are in it too), then in
    /// leaderboard order.
    static func parseLeaderboard(_ data: Data) -> [Player] {
        guard let board = try? decoder.decode(LeaderboardResponse.self, from: data) else { return [] }
        let rows = (board.leaderboard ?? []).compactMap(\.value).enumerated().compactMap { offset, row -> (Int, Bool, Player)? in
            guard let summoner = row.summoner, let name = summoner.gameName.nonEmpty, let tag = summoner.tagline.nonEmpty else { return nil }
            let solo = (summoner.leagueStats ?? []).compactMap(\.value).first { $0.gameType == "SOLORANKED" }?.tierInfo
            let master = ["MASTER", "GRANDMASTER", "CHALLENGER"].contains(solo?.tier ?? "")
            return (row.rank ?? offset + 1, master, Player(name: name, tag: tag, proName: summoner.player?.value?.nickname.nonEmpty,
                                                         tier: solo.flatMap(tierText)))
        }
        return rows.sorted { ($0.1 ? 0 : 1, $0.0) < ($1.1 ? 0 : 1, $1.0) }.map(\.2)
    }

    /// The player's newest solo queue game on the champion that ended with a finished build, if their recent games
    /// have one (a game lost early shows a half-built inventory, which says little).
    @MainActor
    static func parseBuild(_ data: Data, champion: Int, player: Player) -> ProBuild? {
        guard let response = try? decoder.decode(MatchesResponse.self, from: data) else { return nil }
        for game in (response.data?.gameHistory ?? []).compactMap(\.value) {
            guard game.gameType == "SOLORANKED", let id = game.id else { continue }
            let people = (game.participants ?? []).compactMap(\.value)
            let me = people.first { $0.summoner?.gameName == player.name && $0.summoner?.tagline == player.tag } ?? people.first
            guard let me, me.championId == champion, let items = me.items, let stats = me.stats, let result = stats.result,
                  items.filter({ (DataDragon.shared.item($0)?.total ?? 0) >= 2000 }).count >= minFinished else { continue }
            return ProBuild(
                id: id, player: player.name, tag: player.tag, proName: player.proName, tier: player.tier, champion: champion,
                win: result == "WIN", kills: stats.kill ?? 0, deaths: stats.death ?? 0, assists: stats.assist ?? 0,
                cs: (stats.minionKill ?? 0) + (stats.neutralMinionKill ?? 0), seconds: game.gameLengthSecond ?? 0, date: game.createdAt.flatMap(Self.date(from:)),
                keystone: me.rune?.primaryRuneId, primaryTree: me.rune?.primaryPageId, secondaryTree: me.rune?.secondaryPageId,
                items: items
            )
        }
        return nil
    }

    private static func tierText(_ info: TierInfo) -> String? {
        guard let tier = info.tier?.capitalized else { return nil }
        let points = info.lp.map { "\($0) LP" }
        // Master and up have no divisions.
        if ["Master", "Grandmaster", "Challenger"].contains(tier) { return [tier, points].compactMap { $0 }.joined(separator: " ") }
        return ([[tier, info.division.map { RankInfo.roman($0) }].compactMap { $0 }.joined(separator: " ")] + [points].compactMap { $0 }).joined(separator: " · ")
    }

    private static func date(from text: String) -> Date? {
        ISO8601DateFormatter().date(from: text)
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private struct LeaderboardResponse: Decodable {
        var leaderboard: [Lossy<Row>]?

        struct Row: Decodable {
            var rank: Int?
            var summoner: Summoner?
        }

        struct Summoner: Decodable {
            var gameName: String?
            var tagline: String?
            var leagueStats: [Lossy<LeagueStat>]?
            var player: Lossy<ProPlayer>?
        }

        struct LeagueStat: Decodable {
            var gameType: String?
            var tierInfo: TierInfo?
        }

        struct ProPlayer: Decodable {
            var nickname: String?
        }
    }

    private struct TierInfo: Decodable {
        var tier: String?
        var division: Int?
        var lp: Int?
    }

    private struct MatchesResponse: Decodable {
        var data: Payload?

        struct Payload: Decodable {
            var gameHistory: [Lossy<Game>]?
        }

        struct Game: Decodable {
            var id: String?
            var createdAt: String?
            var gameType: String?
            var gameLengthSecond: Int?
            var participants: [Lossy<Participant>]?
        }

        struct Participant: Decodable {
            var championId: Int?
            var items: [Int]?
            var summoner: Name?
            var rune: Rune?
            var stats: Stats?
        }

        struct Name: Decodable {
            var gameName: String?
            var tagline: String?
        }

        struct Rune: Decodable {
            var primaryPageId: Int?
            var primaryRuneId: Int?
            var secondaryPageId: Int?
        }

        struct Stats: Decodable {
            var kill: Int?
            var death: Int?
            var assist: Int?
            var minionKill: Int?
            /// Jungle camps, which `minion_kill` leaves out (a jungler's CS is mostly these).
            var neutralMinionKill: Int?
            var result: String?
        }
    }
}
