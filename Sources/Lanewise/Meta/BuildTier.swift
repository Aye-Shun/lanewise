import Foundation

/// Which OP.GG rank tier builds and matchups come from, resolved from the setting and the player's rank.
@MainActor
enum BuildTier {
    /// The OP.GG `tier` argument for builds in Summoner's Rift and Flex now, or nil for OP.GG's default
    /// (Emerald and above). Use `filter(in:)` for a request: other modes don't take it.
    static var currentFilter: String? {
        filter(for: AppSettings.shared.buildTier, rank: AccountStore.shared.buildRank,
               lastKnownTier: AppSettings.shared.lastKnownTier)
    }

    /// The tier to request for a game mode. Only Summoner's Rift and Flex are split by rank; ARAM, URF and
    /// Nexus Blitz data is all ranks (and OP.GG's default there is all ranks, not Emerald and above).
    static func filter(in mode: GameMode) -> String? {
        mode.isRift ? currentFilter : "all"
    }

    /// The tier to request for a champion that isn't the player's: OP.GG's default (Emerald and above) on
    /// Summoner's Rift and Flex whatever the setting says, all ranks elsewhere.
    static func filter(in mode: GameMode, sample: ChampionSample) -> String? {
        sample == .mine ? filter(in: mode) : (mode.isRift ? nil : "all")
    }

    /// Fewer games than this and a rank's data is too thin to show on its own. Diamond and above
    /// usually fall under it for a single champion, so those players mostly see Emerald and above.
    static let thinRuneGames = 300, thinCoreGames = 100

    /// `.emeraldPlus` sends no tier (so cache keys match the time before this setting existed),
    /// `.all` sends "all", and `.mine` sends the player's own group of ranks, or "all" for an unranked player:
    /// Iron to Emerald each on their own, Diamond as "diamond_plus" and Master, Grandmaster and Challenger
    /// together as "master_plus" (a single tier up there has far too few games).
    /// The rank arrives after launch, so until then the last known tier stands in for it.
    static func filter(for preference: BuildTierPreference, rank: RankInfo?, lastKnownTier: String?) -> String? {
        switch preference {
        case .emeraldPlus: return nil
        case .all: return "all"
        case .mine:
            guard let tier = (rank.map { $0.isRanked ? $0.tier : "" } ?? lastKnownTier)?.uppercased() else { return "all" }
            switch tier {
            case "IRON", "BRONZE", "SILVER", "GOLD", "PLATINUM", "EMERALD": return tier.lowercased()
            case "DIAMOND": return "diamond_plus"
            case "MASTER", "GRANDMASTER", "CHALLENGER": return "master_plus"
            default: return "all"
            }
        }
    }

    /// The wider groups of ranks to try, nearest first, when `filter` has too few games: Emerald and above
    /// first for anyone at Emerald or higher, then all ranks. Below Emerald (and for all ranks) there is no
    /// middle step. nil is OP.GG's default, which already is Emerald and above.
    static func broaderFilters(than filter: String?) -> [String] {
        switch filter {
        case "all": []
        case "emerald", "diamond_plus", "master_plus": ["emerald_plus", "all"]
        default: ["all"]
        }
    }

    /// "Gold", "Emerald+", "Diamond+", "Master+" (Master and up), "All ranks".
    static func label(_ filter: String?) -> String {
        guard let filter else { return "Emerald+" }
        if filter == "all" { return "All ranks" }
        if filter.hasSuffix("_plus") { return filter.dropLast(5).capitalized + "+" }
        return filter.capitalized
    }
}
