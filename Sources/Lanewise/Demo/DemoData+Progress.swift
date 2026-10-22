import Foundation

// Sample data for the Progress screen and the Champion Pool.
extension DemoData {
    // MARK: - Challenges

    /// A challenge in progress and a few finished ones. The challenge starts just before the second-newest sample
    /// session game, so the newest two count and how it stands doesn't depend on when the preview runs. Everything is
    /// dated from the newest game, so it stays the same while the preview is open. `games` are `SessionStore`'s
    /// sample games.
    static func challenges(games: [SessionStore.Game]) -> ChallengeStore.Saved {
        let newest = games.sorted { $0.endedAt > $1.endedAt }
        let now = newest.first?.endedAt ?? Date()
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }
        return ChallengeStore.Saved(
            active: ChallengeStore.Active(kind: .cs6, startedAt: newest.dropFirst().first.map { $0.endedAt.addingTimeInterval(-1) } ?? now),
            history: [
                .init(kind: .deaths, startedAt: ago(11), finishedAt: ago(9), hits: 3, played: 4, completed: true),
                .init(kind: .kda, startedAt: ago(17), finishedAt: ago(12), hits: 2, played: 5, completed: false),
                .init(kind: .vision, startedAt: ago(24), finishedAt: ago(19), hits: 3, played: 5, completed: true),
            ]
        )
    }

    // MARK: - Champion pool

    @MainActor private static var poolCache: [HistoryGame]?

    /// Sixty sample Summoner's Rift games for the Champion Pool: the sample match history, then forty older ones
    /// with enough of a spread (a mid main who wins, a second mid and a top and bot pick that do fine, and two
    /// picks that lose most games) for every part of the screen to have something to show.
    @MainActor
    static func poolGames() -> [HistoryGame] {
        if let poolCache { return poolCache }
        let recent = history()
        var rng = SeededGenerator(seed: 11)
        // Champion, games, wins; older than the sample history.
        let older: [(champion: Int, games: Int, wins: Int)] = [
            (103, 9, 6), (238, 4, 3), (157, 8, 3), (64, 6, 2), (122, 5, 3), (86, 3, 2), (222, 3, 2), (145, 2, 1),
        ]
        var results = older.flatMap { entry in (0..<entry.games).map { (champion: entry.champion, win: $0 < entry.wins) } }
        results.shuffle(using: &rng)

        var oldest = recent.last?.createdAt ?? Date()
        var games = recent
        for (index, result) in results.enumerated() {
            let minutes = Int.random(in: 22...37, using: &rng)
            oldest = oldest.addingTimeInterval(-Double(Int.random(in: 4...9, using: &rng)) * 3600)
            let me = HistoryPlayer(
                id: 1, puuid: "demo-2", name: "Moonlit Fox#NA1", championId: result.champion, teamId: 100, win: result.win,
                kills: result.win ? Int.random(in: 4...12, using: &rng) : Int.random(in: 1...8, using: &rng),
                deaths: result.win ? Int.random(in: 1...6, using: &rng) : Int.random(in: 4...10, using: &rng),
                assists: Int.random(in: 3...14, using: &rng), cs: minutes * Int.random(in: 5...8, using: &rng),
                gold: 300 * minutes, damage: 600 * minutes, vision: Int.random(in: 10...40, using: &rng), level: 16,
                items: Array(repeating: 0, count: 7), spells: [4, 14], keystone: 8112, secondaryStyle: 8200,
                position: position(forChampion: result.champion)
            )
            games.append(HistoryGame(
                gameId: 7_000_220 + index, createdAt: oldest, durationSeconds: minutes * 60,
                queueId: index % 6 == 5 ? 440 : 420, mapId: 11, gameMode: "CLASSIC", me: me
            ))
        }
        poolCache = games
        return games
    }
}
