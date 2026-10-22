import Foundation

// Sample data for the top players' builds in Draft: made-up players (no real account), a mix of rune pages that
// match the common page's trees and ones that don't, so both buttons show.
extension DemoData {
    /// Five sample ranked games on `champion`, newest first.
    static func proBuilds(champion: Int, now: Date = Date()) -> [ProBuild] {
        // Player, alias, tier, win, K/D/A, CS, minutes, hours ago, keystone, primary tree, secondary tree, items.
        let rows: [(String, String, String?, String, Bool, (Int, Int, Int), Int, Int, Double, (Int, Int, Int), [Int])] = [
            ("Glasscannon", "KR1", "Foxwood", "Master 721 LP", true, (9, 2, 11), 261, 31, 2, (8112, 8100, 8200), [3118, 4645, 3157, 3020, 3089, 3135]),
            ("Nine Tails", "0412", nil, "Master 679 LP", true, (6, 3, 14), 248, 29, 5, (8112, 8100, 8200), [3100, 3118, 4645, 3158, 3089, 3157]),
            ("Orb Walker", "mid", nil, "Master 604 LP", false, (4, 7, 6), 233, 34, 9, (8214, 8200, 8300), [3118, 4645, 3102, 3020, 3135, 3165]),
            ("Foxfire Fan", "KR1", nil, "Diamond I · 75 LP", true, (11, 4, 8), 279, 33, 21, (8112, 8100, 8200), [4645, 3118, 3157, 3020, 3135, 3116]),
            ("Charmed Only", "KR2", nil, "Master 512 LP", false, (3, 6, 9), 205, 27, 30, (8230, 8200, 8100), [3118, 3003, 3157, 3158, 4645]),
        ]
        return rows.enumerated().map { index, row in
            ProBuild(
                id: "demo-\(champion)-\(index)", player: row.0, tag: row.1, proName: row.2, tier: row.3, champion: champion,
                win: row.4, kills: row.5.0, deaths: row.5.1, assists: row.5.2, cs: row.6, seconds: row.7 * 60,
                date: now.addingTimeInterval(-row.8 * 3600), keystone: row.9.0, primaryTree: row.9.1, secondaryTree: row.9.2,
                items: row.10
            )
        }
    }
}
