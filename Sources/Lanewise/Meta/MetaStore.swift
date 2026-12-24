import Foundation
import Observation

enum MetaLoad<T> {
    case loading
    case loaded(T)
    case failed(String)

    var value: T? {
        if case .loaded(let value) = self { return value }
        return nil
    }
}

/// Whose champion a request is for. The player's own follows Builds from; everyone else's is read for a damage type,
/// usual spells or keystone, none of which depends on rank, so it is OP.GG's default sample in one request.
enum ChampionSample {
    case mine, other
}

/// Fetches and caches OP.GG meta data for the UI. Views request what they need with
/// `.task(id:)` and read the results back from the observable dictionaries.
@Observable @MainActor
final class MetaStore {
    static let shared = MetaStore()

    private(set) var champions: [String: MetaLoad<ChampionMeta>] = [:]
    /// Most-played position per champion key, from OP.GG's lane meta (used for enemies in champ select).
    private(set) var primaryPositions: [Int: MetaPosition] = [:]
    /// OP.GG's lane meta (tier, win/pick/ban rate, ...) for every champion in each position.
    private(set) var laneMeta: [MetaPosition: [LaneMetaEntry]] = [:]
    /// Share of each champion's games played in each position.
    private(set) var roleRates: [Int: [MetaPosition: Double]] = [:]
    private(set) var matchups: [String: MetaLoad<LaneMatchup>] = [:]
    private(set) var augments: [Int: MetaLoad<[AramAugment]>] = [:]
    private var laneMetaRequested: Date?
    /// The lane meta request that is running, for everyone who needs its answer.
    @ObservationIgnored private var laneMetaLoad: Task<Void, Never>?
    /// When lane meta last failed to load; it is only tried again after `retryAfter`.
    private var laneMetaFailedAt: Date?
    /// When each entry was loaded; entries older than `maxAge` are fetched again.
    private var loadedAt: [String: Date] = [:]
    /// When each entry last failed; a failed entry is only tried again after `retryAfter`.
    private var failedAt: [String: Date] = [:]
    /// Modes OP.GG rejected (the key is `metaMode`), and when.
    private var unavailableModes: [String: Date] = [:]
    /// Champion entries being fetched again because they went stale; their old data stays up meanwhile.
    private var refreshing: Set<String> = []
    private static let maxAge: TimeInterval = 6 * 3600
    private static let retryAfter: TimeInterval = 120
    private static let unavailableFor: TimeInterval = 30 * 60

    private static let analysisFields = [
        "data.summary.average_stats.{play,win_rate,pick_rate,ban_rate,kda,tier,rank}",
        "data.damage_type",
        "data.runes.{id,primary_page_id,primary_rune_ids[],secondary_page_id,secondary_rune_ids[],stat_mod_ids[],play,win,pick_rate}",
        "data.starter_items.{ids[],play,win,pick_rate}",
        "data.core_items.{ids[],play,win,pick_rate}",
        "data.boots.{ids[],play,win,pick_rate}",
        "data.fourth_items[].{ids[],play,win,pick_rate}",
        "data.fifth_items[].{ids[],play,win,pick_rate}",
        "data.sixth_items[].{ids[],play,win,pick_rate}",
        "data.last_items[].{ids[],play,win,pick_rate}",
        "data.summoner_spells.{ids[],play,win,pick_rate}",
        "data.skills.{order[],pick_rate}",
        "data.skill_masteries.{ids[],pick_rate}",
        "data.weak_counters[].{champion_id,champion_name,my_win_rate,counter_win_rate,play}",
        "data.strong_counters[].{champion_id,champion_name,my_win_rate,counter_win_rate,play}",
        "data.summary.positions[].counters[].{champion_id,champion_name,play,win}",
    ] + ["top", "jungle", "mid", "adc", "support"].map {
        // The champion's own role isn't among them; asking for it is answered with a note, not an error.
        "data.synergies.\($0)[].{champion_id,synergy_champion_id,synergy_champion_name,win_rate,play,score_rank}"
    }

    private static let laneMetaFields = MetaPosition.allCases.map {
        "data.positions.\($0.rawValue)[].{champion,play,win,win_rate,pick_rate,ban_rate,role_rate,tier,rank,rank_prev_patch,is_rip,kda}"
    }

    private static let augmentFields = ["data.augments[].{id,name,desc,tier,performance,popular}"]

    /// The key includes the build tier, so views re-request (and the old tier's data stays cached)
    /// when the setting changes or the player's rank arrives. Only Summoner's Rift and Flex are split by
    /// rank; every other mode uses "all" (`BuildTier.filter(in:)`), so its key never changes.
    static func championKey(_ champion: Int, _ position: MetaPosition?, _ mode: GameMode, sample: ChampionSample = .mine) -> String {
        championKey(champion, position, mode, filter: BuildTier.filter(in: mode, sample: sample), sample: sample)
    }

    /// Other players' champions keep entries of their own: they never widen, so they must not stand in for the player's.
    private static func championKey(_ champion: Int, _ position: MetaPosition?, _ mode: GameMode, filter: String?, sample: ChampionSample) -> String {
        "\(champion)|\(position?.rawValue ?? "-")|\(mode.metaMode ?? "-")|\(filter ?? "default")" + (sample == .other ? "|other" : "")
    }

    func champion(_ champion: Int?, _ position: MetaPosition?, _ mode: GameMode, sample: ChampionSample = .mine) -> MetaLoad<ChampionMeta>? {
        guard let champion else { return nil }
        return champions[Self.championKey(champion, position ?? primaryPositions[champion], mode, sample: sample)]
    }

    /// False while OP.GG is rejecting this mode's requests (it is currently refusing every URF and
    /// Nexus Blitz position, so only modes without roles are flagged); checked again after 30 minutes.
    func isModeAvailable(_ mode: GameMode) -> Bool {
        guard let name = mode.metaMode, let since = unavailableModes[name] else { return true }
        return Date().timeIntervalSince(since) >= Self.unavailableFor
    }

    /// Loads popular data for a champion. With no position (enemies in champ select), the
    /// champion's most-played position is used. The player's own champion in Summoner's Rift and Flex asks for
    /// their build tier and widens it when it has too few games (Emerald and up widen to Emerald and above, then all ranks;
    /// lower tiers go straight to all ranks). Everyone else's champion asks once for OP.GG's default (Emerald and above),
    /// and modes other than the Rift ask for all ranks once; neither widens.
    func ensureChampion(_ champion: Int?, _ position: MetaPosition?, _ mode: GameMode, sample: ChampionSample = .mine) async {
        guard let champion, let modeName = mode.metaMode else { return }
        if position == nil { await ensureLaneMeta() }
        let resolved = position ?? primaryPositions[champion] ?? .mid
        let filter = BuildTier.filter(in: mode, sample: sample)
        let key = Self.championKey(champion, position ?? primaryPositions[champion], mode, filter: filter, sample: sample)
        guard isModeAvailable(mode) else {
            if champions[key] == nil { champions[key] = .failed(Self.unavailableMessage(mode)) }
            return
        }
        let stale = loadedAt[key].map { Date().timeIntervalSince($0) > Self.maxAge } ?? false
        let failedLately = failedAt[key].map { Date().timeIntervalSince($0) <= Self.retryAfter } ?? false
        let refreshDue = stale && !failedLately && !refreshing.contains(key)
        guard champions[key] == nil || refreshDue || canRetry(champions[key], key) else { return }
        guard let info = DataDragon.shared.champion(champion) else { return }

        // Data that has only gone stale (6 hours) stays on screen while it is fetched again, and afterwards if OP.GG
        // can't be reached: an old build mid-game beats a spinner or an error where Next Item was.
        let previous = champions[key]?.value
        if previous == nil { champions[key] = .loading } else { refreshing.insert(key) }
        defer { refreshing.remove(key) }
        do {
            func fetch(_ tier: String?) async throws -> OPAnalysisData {
                var arguments: [String: OPArg] = [
                    "game_mode": .string(modeName), "champion": .string(info.opggName),
                    "position": .string(mode.metaPositionArgument(resolved)),
                ]
                if let tier { arguments["tier"] = .string(tier) }
                let data = try await OPGGClient.shared.call(tool: "lol_get_champion_analysis", arguments: arguments,
                                                            fields: Self.analysisFields, accepts: OPGGPayload.hasAnalysis)
                guard let payload = try Self.decoder.decode(OPResponse.self, from: data).data else {
                    throw OPGGClient.OPGGError.badResponse
                }
                return payload
            }
            var meta = ChampionMeta(try await fetch(filter), rankFilter: filter, requestedFilter: filter)
            // Too few games at this rank to trust: widen to the next group of ranks (Emerald and above for
            // Emerald players and up, then all ranks), and say so. Modes that ask for "all" have nothing wider.
            for broader in sample == .mine ? BuildTier.broaderFilters(than: filter) : [] where meta.isThin {
                do {
                    meta = ChampionMeta(try await fetch(broader), rankFilter: broader, requestedFilter: filter)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    continue  // try the next wider tier; keep the narrower data if all of them fail
                }
            }
            champions[key] = .loaded(meta)
            loadedAt[key] = Date()
            failedAt[key] = nil
        } catch is CancellationError {
            if previous == nil { champions[key] = nil }
        } catch OPGGClient.OPGGError.invalidArguments where !mode.hasRoles {
            // OP.GG refuses every position for these modes. Elsewhere one rejected request is only that request's failure.
            unavailableModes[modeName] = Date()
            champions[key] = .failed(Self.unavailableMessage(mode))
            failedAt[key] = Date()
        } catch {
            if previous == nil { champions[key] = .failed(error.localizedDescription) }
            failedAt[key] = Date()
        }
    }

    /// Returns once the lane meta is there or has failed. Several parts of Draft ask at the same moment, and what they
    /// ask next depends on it (an enemy without a known role is read in the role they play most), so a request that is
    /// already running is waited for.
    func ensureLaneMeta() async {
        if let running = laneMetaLoad {
            await running.value
            return
        }
        let load = Task { await loadLaneMeta() }
        laneMetaLoad = load
        await load.value
        laneMetaLoad = nil
    }

    private func loadLaneMeta() async {
        // The rows are matched to champions by name: without the static data they would all be dropped, and the empty
        // result kept for six hours.
        guard !DataDragon.shared.champions.isEmpty else { return }
        if let requested = laneMetaRequested, Date().timeIntervalSince(requested) < Self.maxAge { return }
        if let failed = laneMetaFailedAt, Date().timeIntervalSince(failed) < Self.retryAfter { return }
        laneMetaRequested = Date()
        guard let data = try? await OPGGClient.shared.call(
            tool: "lol_list_lane_meta_champions", arguments: ["position": "all"], fields: Self.laneMetaFields,
            accepts: OPGGPayload.hasLaneMeta
        ), let parsed = Self.parseLaneMeta(data) else {
            laneMetaRequested = nil
            laneMetaFailedAt = Date()
            return
        }
        laneMetaFailedAt = nil

        var best: [Int: (MetaPosition, Int)] = [:]
        var rates: [Int: [MetaPosition: Double]] = [:]
        for (position, entries) in parsed {
            for entry in entries {
                let play = entry.play ?? 0
                if play > (best[entry.champion]?.1 ?? -1) { best[entry.champion] = (position, play) }
                if let rate = entry.roleRate { rates[entry.champion, default: [:]][position] = rate }
            }
        }
        laneMeta = parsed
        roleRates = rates
        primaryPositions = best.mapValues(\.0)
    }

    /// The last try for the lane meta failed and there is none from before: it isn't loading, it's unavailable (and is
    /// tried again after `retryAfter`).
    var laneMetaFailed: Bool { laneMeta.isEmpty && laneMetaFailedAt != nil }

    func laneMetaEntry(_ champion: Int, _ position: MetaPosition) -> LaneMetaEntry? {
        laneMeta[position]?.first { $0.champion == champion }
    }

    // MARK: - Lane matchups

    static func matchupKey(_ my: Int, _ opponent: Int, _ position: MetaPosition) -> String {
        "\(my)|\(opponent)|\(position.rawValue)"
    }

    func matchup(_ my: Int?, _ opponent: Int?, _ position: MetaPosition?) -> MetaLoad<LaneMatchup>? {
        guard let my, let opponent, let position else { return nil }
        return matchups[Self.matchupKey(my, opponent, position)]
    }

    /// Loads OP.GG's lane matchup guide (about 47 KB) for the user's own lane. Summoner's Rift only.
    func ensureMatchup(_ my: Int?, _ opponent: Int?, _ position: MetaPosition?) async {
        guard let my, let opponent, let position, GameMonitor.shared.gameMode.isRift else { return }
        let key = Self.matchupKey(my, opponent, position)
        let stale = loadedAt[key].map { Date().timeIntervalSince($0) > Self.maxAge } ?? false
        guard matchups[key] == nil || stale || canRetry(matchups[key], key) else { return }
        guard let mine = DataDragon.shared.champion(my), let theirs = DataDragon.shared.champion(opponent) else { return }

        matchups[key] = .loading
        do {
            let data = try await OPGGClient.shared.call(
                tool: "lol_get_lane_matchup_guide",
                arguments: ["position": .string(position.rawValue), "my_champion": .string(mine.opggName),
                            "opponent_champion": .string(theirs.opggName)],
                accepts: OPGGPayload.hasMatchup
            )
            guard let matchup = Self.parseMatchup(data, my: my, opponent: opponent, position: position) else {
                throw OPGGClient.OPGGError.badResponse
            }
            matchups[key] = .loaded(matchup)
            loadedAt[key] = Date()
            failedAt[key] = nil
        } catch is CancellationError {
            matchups[key] = nil
        } catch {
            matchups[key] = .failed(error.localizedDescription)
            failedAt[key] = Date()
        }
    }

    // MARK: - ARAM augments

    /// Loads the augments OP.GG lists for a champion (about 170, each with a tier, a performance score and
    /// a popularity; the unnamed ones and the ones nobody took are dropped, which leaves about 60).
    func ensureAugments(_ champion: Int?) async {
        guard let champion else { return }
        let key = "augments|\(champion)"
        let stale = loadedAt[key].map { Date().timeIntervalSince($0) > Self.maxAge } ?? false
        guard augments[champion] == nil || stale || canRetry(augments[champion], key) else { return }

        augments[champion] = .loading
        do {
            let data = try await OPGGClient.shared.call(
                tool: "lol_list_aram_augments", arguments: ["champion_id": .int(champion)], fields: Self.augmentFields,
                accepts: OPGGPayload.hasAugments
            )
            augments[champion] = .loaded(try Self.parseAugments(data))
            loadedAt[key] = Date()
            failedAt[key] = nil
        } catch is CancellationError {
            augments[champion] = nil
        } catch {
            augments[champion] = .failed(error.localizedDescription)
            failedAt[key] = Date()
        }
    }

    // MARK: - Parsing

    static func parseLaneMeta(_ data: Data) -> [MetaPosition: [LaneMetaEntry]]? {
        guard let response = try? decoder.decode(OPLaneMetaResponse.self, from: data), response.data != nil else { return nil }
        var result: [MetaPosition: [LaneMetaEntry]] = [:]
        for position in MetaPosition.allCases {
            result[position] = (response.data?.positions?[position.rawValue] ?? []).compactMap(\.value).compactMap { entry in
                guard let name = entry.champion, let key = DataDragon.shared.champion(named: name)?.key else { return nil }
                // OP.GG rounds `win_rate` to a whole percent; wins over games tells 51.3% from 50.6%.
                return LaneMetaEntry(champion: key, position: position, tier: entry.tier, rank: entry.rank,
                                     rankPrevPatch: entry.rankPrevPatch, play: entry.play,
                                     winRate: OPStat.rate(win: entry.win, play: entry.play) ?? entry.winRate,
                                     pickRate: entry.pickRate, banRate: entry.banRate, roleRate: entry.roleRate,
                                     isRip: entry.isRip ?? false, kda: entry.kda)
            }
        }
        return result
    }

    static func parseAugments(_ data: Data) throws -> [AramAugment] {
        let response = try decoder.decode(OPAugmentsResponse.self, from: data)
        guard let augments = response.data?.augments else { throw OPGGClient.OPGGError.badResponse }
        // Augments nobody took have meaningless scores (up to 170), so only ones with takers are kept.
        return augments.compactMap(\.value).compactMap(AramAugment.init).filter { ($0.popularity ?? 1) > 0 }
    }

    static func parseMatchup(_ data: Data, my: Int, opponent: Int, position: MetaPosition) -> LaneMatchup? {
        guard let response = try? decoder.decode(OPMatchupResponse.self, from: data) else { return nil }
        return LaneMatchup(response, myChampion: my, opponent: opponent, position: position)
    }

    // MARK: - Helpers

    /// A failed entry is retried after `retryAfter`, not on every request.
    private func canRetry<T>(_ load: MetaLoad<T>?, _ key: String) -> Bool {
        guard case .failed? = load else { return false }
        return failedAt[key].map { Date().timeIntervalSince($0) > Self.retryAfter } ?? true
    }

    private static func unavailableMessage(_ mode: GameMode) -> String {
        "OP.GG has no \(mode.label) builds right now"
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()
}

extension ChampionMeta {
    /// Too few games behind the rune page or core build to trust at one rank.
    @MainActor
    var isThin: Bool {
        (runes?.play ?? 0) < BuildTier.thinRuneGames || (core?.play ?? 0) < BuildTier.thinCoreGames
    }
}
