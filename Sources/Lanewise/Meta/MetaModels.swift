import Foundation

// Codable shapes for OP.GG payloads. The champion-analysis tool returns single objects
// (`runes`, `boots`, ...) while the matchup guide returns arrays of the same shapes, so those
// fields decode through `OneOrMany`.

struct OneOrMany<T: Decodable>: Decodable {
    let values: [T]

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let many = try? container.decode([Lossy<T>].self) {
            values = many.compactMap(\.value)
        } else if let one = try? container.decode(T.self) {
            values = [one]
        } else {
            values = []
        }
    }
}

struct OPStat {
    static func rate(win: Int?, play: Int?) -> Double? {
        guard let win, let play, play > 0 else { return nil }
        return Double(win) / Double(play)
    }
}

struct OPItemSet: Decodable, Hashable {
    var ids: [Int]?
    var play: Int?
    var win: Int?
    var pickRate: Double?

    var items: [Int] { ids ?? [] }
    var winRate: Double? { OPStat.rate(win: win, play: play) }
}

struct OPRunePage: Decodable, Hashable {
    var id: Int?
    var primaryPageId: Int?
    var primaryRuneIds: [Int]?
    var secondaryPageId: Int?
    var secondaryRuneIds: [Int]?
    var statModIds: [Int]?
    var play: Int?
    var win: Int?
    var pickRate: Double?

    var winRate: Double? { OPStat.rate(win: win, play: play) }
    var keystone: Int? { primaryRuneIds?.first }
    var allPerkIDs: [Int] { (primaryRuneIds ?? []) + (secondaryRuneIds ?? []) + (statModIds ?? []) }
    var isComplete: Bool { primaryPageId != nil && secondaryPageId != nil && allPerkIDs.count == 9 }
}

struct OPSpellSet: Decodable, Hashable {
    var ids: [Int]?
    var play: Int?
    var win: Int?
    var pickRate: Double?
}

struct OPSkills: Decodable, Hashable {
    /// Level-by-level skill order ("Q", "W", "E", "R", ...).
    var order: [String]?
    var pickRate: Double?
}

struct OPSkillMasteries: Decodable, Hashable {
    /// Max order, e.g. ["Q", "W", "E"].
    var ids: [String]?
    var pickRate: Double?
}

struct OPCounter: Decodable, Hashable {
    var championId: Int?
    var championName: String?
    var myWinRate: Double?
    var counterWinRate: Double?
    var play: Int?
}

struct OPRawCounter: Decodable, Hashable {
    var championId: Int?
    var championName: String?
    var play: Int?
    var win: Int?
}

struct OPSynergy: Decodable, Hashable {
    var championId: Int?
    var synergyChampionId: Int?
    var synergyChampionName: String?
    var winRate: Double?
    var play: Int?
    var scoreRank: Int?
}

/// The champions this one wins most with, by the role they play. OP.GG leaves out the champion's own role.
struct OPSynergies: Decodable, Hashable {
    var top: [OPSynergy]?
    var jungle: [OPSynergy]?
    var mid: [OPSynergy]?
    var adc: [OPSynergy]?
    var support: [OPSynergy]?

    func partners(_ role: MetaPosition) -> [OPSynergy] {
        switch role {
        case .top: top ?? []
        case .jungle: jungle ?? []
        case .mid: mid ?? []
        case .adc: adc ?? []
        case .support: support ?? []
        }
    }

    /// The partners of one role.
    struct RolePartners: Hashable, Identifiable {
        let role: MetaPosition
        let partners: [OPSynergy]
        var id: MetaPosition { role }
    }

    /// The roles OP.GG has partners for, in map order, each with the higher win rate first.
    var byRole: [RolePartners] {
        var result: [RolePartners] = []
        for role in MetaPosition.allCases {
            let listed = partners(role).filter { $0.synergyChampionId != nil }
            guard !listed.isEmpty else { continue }
            let sorted = listed.sorted { ($0.winRate ?? 0) > ($1.winRate ?? 0) }
            result.append(RolePartners(role: role, partners: sorted))
        }
        return result
    }
}

struct OPAverageStats: Decodable, Hashable {
    var play: Int?
    var winRate: Double?
    var pickRate: Double?
    var banRate: Double?
    var kda: Double?
    var tier: Int?
    var rank: Int?
}

struct OPSummary: Decodable {
    var averageStats: OPAverageStats?
    /// A position the champion isn't played in comes as `null` (more often at a single rank).
    var positions: [Lossy<Position>]?

    struct Position: Decodable {
        var counters: [Lossy<OPRawCounter>]?
    }
}

struct OPAnalysisData: Decodable {
    var summary: OPSummary?
    var damageType: String?
    var runes: OneOrMany<OPRunePage>?
    var starterItems: OneOrMany<OPItemSet>?
    var coreItems: OneOrMany<OPItemSet>?
    var boots: OneOrMany<OPItemSet>?
    var fourthItems: OneOrMany<OPItemSet>?
    var fifthItems: OneOrMany<OPItemSet>?
    var sixthItems: OneOrMany<OPItemSet>?
    var lastItems: OneOrMany<OPItemSet>?
    var summonerSpells: OneOrMany<OPSpellSet>?
    var skills: OneOrMany<OPSkills>?
    var skillMasteries: OneOrMany<OPSkillMasteries>?
    var weakCounters: [Lossy<OPCounter>]?
    var strongCounters: [Lossy<OPCounter>]?
    var synergies: OPSynergies?
}

struct OPResponse: Decodable {
    var data: OPAnalysisData?
}

/// `lol_get_lane_matchup_guide`: the same arrays as the analysis tool (as plain JSON, not class
/// notation) plus the head-to-head table and the guide's text fields.
struct OPMatchupResponse: Decodable {
    var myChampion: String?
    var opponentChampion: String?
    var data: OPMatchupData?
}

struct OPMatchupData: Decodable {
    var runes: OneOrMany<OPRunePage>?
    var starterItems: OneOrMany<OPItemSet>?
    var coreItems: OneOrMany<OPItemSet>?
    var boots: OneOrMany<OPItemSet>?
    var summonerSpells: OneOrMany<OPSpellSet>?
    var skills: OneOrMany<OPSkills>?
    var skillMasteries: OneOrMany<OPSkillMasteries>?
    /// My champion's record against every opponent in this role; the opponent's entry is the head-to-head.
    var counters: [Lossy<OPRawCounter>]?
    var opponentChampionTip: String?
    var laneAdvantageChampion: String?
    var laneSoloKillAdvantageChampion: String?
    var recommendedPlayStyle: String?
}

/// `lol_list_aram_augments`.
struct OPAugmentsResponse: Decodable {
    var data: Payload?

    struct Payload: Decodable {
        var augments: [Lossy<OPAugment>]?
    }
}

struct OPAugment: Decodable {
    var id: Int?
    var name: String?
    var desc: String?
    var tier: Int?
    var performance: Double?
    var popular: Double?
}

/// `lol_list_lane_meta_champions`, one array of entries per position.
struct OPLaneMetaResponse: Decodable {
    var data: Payload?

    struct Payload: Decodable {
        var positions: [String: [Lossy<Entry>]]?
    }

    struct Entry: Decodable {
        var champion: String?
        var play: Int?
        /// Games won, for a win rate finer than `winRate`, which comes rounded to a whole percent.
        var win: Int?
        var winRate: Double?
        var kda: Double?
        var pickRate: Double?
        var banRate: Double?
        var roleRate: Double?
        var tier: Int?
        var rank: Int?
        var rankPrevPatch: Int?
        var isRip: Bool?
    }
}

/// Whether a payload has the part a screen is built from. OP.GG changes its payloads without notice, and every field is
/// optional, so a renamed one reads as "nothing there": that has to be an error (tried again, and an answer from before
/// used meanwhile) rather than an empty screen that is kept for six hours.
enum OPGGPayload {
    @Sendable static func hasAnalysis(_ data: Data) -> Bool {
        (try? decoder.decode(OPResponse.self, from: data))?.data != nil
    }

    @Sendable static func hasLaneMeta(_ data: Data) -> Bool {
        let positions = (try? decoder.decode(OPLaneMetaResponse.self, from: data))?.data?.positions ?? [:]
        return positions.values.contains { rows in rows.contains { $0.value?.champion != nil } }
    }

    @Sendable static func hasMatchup(_ data: Data) -> Bool {
        (try? decoder.decode(OPMatchupResponse.self, from: data))?.data != nil
    }

    @Sendable static func hasAugments(_ data: Data) -> Bool {
        (try? decoder.decode(OPAugmentsResponse.self, from: data))?.data?.augments != nil
    }

    /// (An empty list is an answer: OP.GG has no comps yet when a set starts.)
    @Sendable static func hasDecks(_ data: Data) -> Bool {
        guard let list = (try? JSONDecoder().decode(TFTDecksResponse.self, from: data))?.data else { return false }
        return list.isEmpty || list.contains { $0.value.flatMap(TFTDeck.init) != nil }
    }

    @Sendable static func hasRecipes(_ data: Data) -> Bool {
        guard let response = try? JSONDecoder().decode(TFTItemsResponse.self, from: data) else { return false }
        return !TFTRecipes(response).isEmpty
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}

// MARK: - Domain models

enum DamageType: String {
    case ad = "AD", ap = "AP", hybrid = "BOTH"
}

/// Popular data for one champion in one role and mode.
struct ChampionMeta {
    var winRate: Double?
    var pickRate: Double?
    var banRate: Double?
    var tier: Int?
    var damageType: DamageType?
    var runes: OPRunePage?
    var starter: OPItemSet?
    var core: OPItemSet?
    var boots: OPItemSet?
    var fourth: [OPItemSet] = []
    var fifth: [OPItemSet] = []
    var sixth: [OPItemSet] = []
    /// The items players finish games with, most built first (`data.last_items`, one item per entry).
    var lateItems: [OPItemSet] = []
    var spells: OPSpellSet?
    var skillOrder: [String] = []
    var skillMaxOrder: [String] = []
    /// Champions that beat this one (good ban ideas), hardest first.
    var hardestMatchups: [OPCounter] = []
    /// Champions this one beats most often, best first (OP.GG's own short list).
    var strongAgainst: [OPCounter] = []
    var synergies: OPSynergies?
    var averageKDA: Double?
    /// Games behind the rune page (else the core build) this data comes from.
    var sampleGames: Int?
    /// All the champion's games in this mode and role this patch, whatever was built.
    var totalGames: Int?
    /// The OP.GG tier these numbers are for ("gold", "diamond_plus", "emerald_plus", "all"); nil is OP.GG's
    /// default, which is Emerald and above in ranked and flex. Summoner's Rift and Flex follow the Builds from
    /// setting; every other mode asks for "all", so it reads "All ranks" there. After a fallback this is the
    /// wider tier that was used (see `requestedFilter`). `BuildTier.label` turns it into text.
    var rankFilter: String?
    /// The tier asked for first (same values as `rankFilter`), which differs from `rankFilter` only after a
    /// fallback: "Few Diamond+ games, showing Emerald+" is `requestedFilter` and `rankFilter`.
    var requestedFilter: String?
    /// The data is broader than the tier asked for because that tier had too few games. Not always all
    /// ranks: Emerald players and up widen to Emerald and above first, so read `rankFilter` for which.
    var isBroaderThanRequested: Bool { rankFilter != requestedFilter }
    /// Up to 3 raw counters (this champion's record against its toughest opponents, win = this champion's
    /// wins) per position it's played in. That's far from a table of every matchup, so the pick board's
    /// Matchup sort doesn't use it; it reads `LaneMatchup.counters`.
    var matchupTable: [Int: OPRawCounter] = [:]

    init(_ data: OPAnalysisData, rankFilter: String? = nil, requestedFilter: String? = nil) {
        let stats = data.summary?.averageStats
        winRate = stats?.winRate
        pickRate = stats?.pickRate
        banRate = stats?.banRate
        tier = stats?.tier
        averageKDA = stats?.kda
        self.rankFilter = rankFilter
        self.requestedFilter = requestedFilter
        damageType = data.damageType.flatMap(DamageType.init(rawValue:))
        runes = data.runes?.values.first
        starter = data.starterItems?.values.first
        core = data.coreItems?.values.first
        boots = data.boots?.values.first
        fourth = data.fourthItems?.values ?? []
        fifth = data.fifthItems?.values ?? []
        sixth = data.sixthItems?.values ?? []
        lateItems = data.lastItems?.values ?? []
        spells = data.summonerSpells?.values.first
        skillOrder = data.skills?.values.first?.order ?? []
        skillMaxOrder = data.skillMasteries?.values.first?.ids ?? []
        sampleGames = runes?.play ?? core?.play
        totalGames = stats?.play
        strongAgainst = (data.strongCounters ?? []).compactMap(\.value)
            .filter { $0.championId != nil && ($0.myWinRate ?? 0) > 0.5 }
            .sorted { ($0.myWinRate ?? 0) > ($1.myWinRate ?? 0) }
        // OP.GG's curated counters can be short; top up from the raw matchup table, keeping
        // only matchups with a meaningful sample.
        var counters = (data.weakCounters ?? []).compactMap(\.value)
        let raw = (data.summary?.positions ?? []).compactMap(\.value).flatMap { ($0.counters ?? []).compactMap(\.value) }
        for entry in raw {
            guard let id = entry.championId, (entry.play ?? 0) >= (matchupTable[id]?.play ?? 0) else { continue }
            matchupTable[id] = entry
        }
        for entry in raw where (entry.play ?? 0) >= 50 && !counters.contains(where: { $0.championId == entry.championId }) {
            counters.append(OPCounter(championId: entry.championId, championName: entry.championName,
                                      myWinRate: OPStat.rate(win: entry.win, play: entry.play), play: entry.play))
        }
        hardestMatchups = counters
            .filter { ($0.myWinRate ?? 1) < 0.5 }
            .sorted { ($0.myWinRate ?? 1) < ($1.myWinRate ?? 1) }
        synergies = data.synergies
    }
}

/// One champion's row in OP.GG's lane meta for a position.
struct LaneMetaEntry: Hashable {
    var champion: Int
    var position: MetaPosition
    /// 1 is OP, 5 is weak.
    var tier: Int?
    var rank: Int?
    var rankPrevPatch: Int?
    var play: Int?
    var winRate: Double?
    var pickRate: Double?
    var banRate: Double?
    /// Share of this champion's games played in this position.
    var roleRate: Double?
    var isRip: Bool
    var kda: Double?
}

enum LaneAdvantage: Hashable {
    case me, opponent, even, unknown
}

/// How my champion fares against one lane opponent, from OP.GG's lane matchup guide.
struct LaneMatchup {
    var myChampion: Int
    var opponent: Int
    var position: MetaPosition
    /// My champion's win rate against this opponent, from the guide's raw head-to-head table.
    var headToHeadWinRate: Double?
    var headToHeadGames: Int?
    var laneAdvantage: LaneAdvantage
    var soloKillAdvantage: LaneAdvantage
    var playStyle: String?
    var opponentTip: String?
    var runes: OPRunePage?
    var starter: OPItemSet?
    var core: [OPItemSet]
    var boots: OPItemSet?
    var spells: OPSpellSet?
    var skillMaxOrder: [String]
    /// My champion's record against every opponent in this role (win = my champion's wins), by champion id.
    /// About 40 rows, the only full table; an opponent's win rate against my champion is 1 minus mine.
    /// The pick board's Matchup sort reads it: one `ensureMatchup(enemyLaner, anyOpponent, position)` makes the
    /// enemy laner "my" champion, and a candidate's win rate against that laner is
    /// `1 - counters[candidate].win / counters[candidate].play`.
    var counters: [Int: OPRawCounter] = [:]

    @MainActor
    init?(_ response: OPMatchupResponse, myChampion: Int, opponent: Int, position: MetaPosition) {
        guard let data = response.data else { return nil }
        self.myChampion = myChampion
        self.opponent = opponent
        self.position = position
        for entry in (data.counters ?? []).compactMap(\.value) {
            guard let id = entry.championId, (entry.play ?? 0) >= (counters[id]?.play ?? 0) else { continue }
            counters[id] = entry
        }
        let versus = counters[opponent]
        headToHeadWinRate = OPStat.rate(win: versus?.win, play: versus?.play)
        headToHeadGames = versus?.play
        let mine = response.myChampion ?? DataDragon.shared.champion(myChampion)?.name
        let theirs = response.opponentChampion ?? DataDragon.shared.champion(opponent)?.name
        laneAdvantage = Self.advantage(data.laneAdvantageChampion, mine: mine, theirs: theirs)
        soloKillAdvantage = Self.advantage(data.laneSoloKillAdvantageChampion, mine: mine, theirs: theirs)
        playStyle = data.recommendedPlayStyle
        opponentTip = data.opponentChampionTip
        runes = data.runes?.values.first
        starter = data.starterItems?.values.first
        core = Array((data.coreItems?.values ?? []).prefix(5))
        boots = data.boots?.values.first
        spells = data.summonerSpells?.values.first
        skillMaxOrder = data.skillMasteries?.values.first?.ids ?? []
    }

    /// The guide names the champion with the edge ("EVEN" for none).
    private static func advantage(_ name: String?, mine: String?, theirs: String?) -> LaneAdvantage {
        func normalized(_ text: String?) -> String? {
            text.map { $0.lowercased().filter { $0.isLetter || $0.isNumber } }
        }
        guard let name = normalized(name), !name.isEmpty else { return .unknown }
        if name == "even" { return .even }
        if name == normalized(mine) { return .me }
        if name == normalized(theirs) { return .opponent }
        return .unknown
    }
}

/// An ARAM Mayhem augment from OP.GG. `tier` is 3, 4 or 5, and about 70% of the rows are tier 5.
/// `performance` is a score, not a win rate: roughly 55 to 100 for augments someone took, but anywhere from 0 to 170
/// for the many tier 5 ones nobody took (`popularity` 0). `popularity` is the share of games that took it.
/// `MetaStore.parseAugments` drops those rows and the ones without a name (over a fifth of the list), so
/// what's left can be ranked by `performance`.
struct AramAugment: Identifiable, Hashable {
    var id: Int
    var name: String
    var desc: String?
    var tier: Int?
    var performance: Double?
    var popularity: Double?

    @MainActor
    init?(_ augment: OPAugment) {
        guard let id = augment.id, let name = augment.name else { return nil }
        self.id = id
        self.name = name
        desc = augment.desc.map(DataDragon.stripTags)
        tier = augment.tier
        performance = augment.performance
        popularity = augment.popular
    }
}

/// OP.GG position names.
enum MetaPosition: String, CaseIterable {
    case top, jungle, mid, adc, support

    init?(clientPosition: String?) {
        switch clientPosition?.uppercased() {
        case "TOP": self = .top
        case "JUNGLE": self = .jungle
        case "MIDDLE", "MID": self = .mid
        case "BOTTOM", "BOT", "ADC": self = .adc
        case "UTILITY", "SUPPORT": self = .support
        default: return nil
        }
    }

    var label: String {
        switch self {
        case .top: "Top"
        case .jungle: "Jungle"
        case .mid: "Mid"
        case .adc: "Bot"
        case .support: "Support"
        }
    }
}
