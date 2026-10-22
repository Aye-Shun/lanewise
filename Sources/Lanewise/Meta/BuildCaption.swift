import Foundation

/// The line under builds and runes that says whose games they come from: "Gold players · 17,438 games".
@MainActor
enum BuildCaption {
    /// "Gold players · 17,438 games", "Ranked Flex · Emerald+ players · 4,210 games", "ARAM · All ranks · 12,030 games".
    /// After a fallback (too few games at the player's rank): "Few Gold games, showing all ranks · 17,438 games".
    static func text(_ meta: ChampionMeta, mode: GameMode) -> String {
        var parts: [String] = []
        // Summoner's Rift (Solo/Duo) is the default; every other mode says what it is.
        if mode != .summonersRift { parts.append(mode.label) }
        if meta.isBroaderThanRequested {
            parts.append("Few \(BuildTier.label(meta.requestedFilter)) games, showing \(lowercasedRanks(BuildTier.label(meta.rankFilter)))")
        } else {
            parts.append(who(meta.rankFilter))
        }
        if let games = meta.sampleGames { parts.append("\(Format.grouped(games)) games") }
        return parts.joined(separator: " · ")
    }

    /// "Gold players", "Emerald+ players", "All ranks": whose games the numbers are.
    static func who(_ filter: String?) -> String {
        filter == "all" ? BuildTier.label(filter) : "\(BuildTier.label(filter)) players"
    }

    /// Just the tier part, for a footer: "Gold players", "Emerald+ players", "all ranks".
    static func source(_ meta: ChampionMeta) -> String {
        lowercasedRanks(who(meta.rankFilter))
    }

    private static func lowercasedRanks(_ text: String) -> String {
        text == "All ranks" ? "all ranks" : text
    }
}
