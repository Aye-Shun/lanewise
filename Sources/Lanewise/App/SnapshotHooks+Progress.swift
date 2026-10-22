import Foundation

extension SnapshotHooks {
    /// Progress track: games, challenges and duo data for the Progress screen and the Champion Pool.
    static func prepareProgress(_ scene: String) async {
        guard scene == "progress" || scene == "pool" else { return }
        let history = MatchHistoryStore.shared
        await ProgressHistory.load(history, atLeast: ChampionPoolView.gamesToLoad)
        let games = ChampionPoolView.games(GameMonitor.shared, history)
        if scene == "progress" { await DuoStatsStore.shared.load(history: history) }

        // Every champion the two screens can show, so none is a blank circle in the render.
        let meta = MetaStore.shared
        let report = ChampionPoolReport(
            games: games, mastery: AccountStore.shared.mastery,
            laneMeta: { meta.laneMetaEntry($0, $1) }, primaryRole: { meta.primaryPositions[$0] }
        )
        var champions = Set(games.map(\.me.championId))
        champions.formUnion(report.byRole.values.flatMap { $0.map(\.champion) })
        champions.formUnion(report.strongThisPatch.map(\.champion))
        champions.formUnion(report.dragDown.map(\.champion))
        champions.formUnion(SessionStore.shared.games.map(\.championId))
        for case .loaded(let detail) in history.details.values { champions.formUnion(detail.players.map(\.championId)) }
        let urls = Set(champions.compactMap { DataDragon.shared.championIcon($0) })
        await withTaskGroup(of: Void.self) { group in
            for url in urls { group.addTask { _ = await ImageCache.shared.image(for: url) } }
        }
    }
}
