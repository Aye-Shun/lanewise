import Foundation

extension SnapshotHooks {
    /// The `probuilds` scene opens the section, which stays closed until clicked (and requests nothing) otherwise.
    static var proBuildsOpen = false

    /// Lanes and draft track: icons and data for the matchup card, pick board, situational items and top players' builds.
    static func prepareLanes(_ scene: String) async {
        proBuildsOpen = scene == "probuilds"
        guard ["draft", "draft-noslot", "champselect", "pickboard", "situational", "probuilds", "plan", "plan-loading"].contains(scene) else { return }
        let monitor = GameMonitor.shared
        let store = MetaStore.shared
        var urls: [URL?] = []

        // The pick board: the lane's champions, and for the Matchup order the enemy laner's table.
        if let position = monitor.myPosition {
            urls += (store.laneMeta[position] ?? []).prefix(24).map { DataDragon.shared.championIcon($0.champion) }
            if pickBoardSort == .matchup, let enemy = LanePrediction.laneOpponent(monitor, store),
               let anchor = PickBoard.anchorOpponent(position: position, enemy: enemy.champion, store: store) {
                await store.ensureMatchup(enemy.champion, anchor, position)
            }
        }

        // The matchup card's row for what the lane opponent usually builds.
        if let opponent = LanePrediction.laneOpponent(monitor, store) {
            await store.ensureChampion(opponent.champion, opponent.position, monitor.gameMode, sample: .other)
            if let theirs = store.champion(opponent.champion, opponent.position, monitor.gameMode, sample: .other)?.value {
                urls += (theirs.core?.items ?? []).map { DataDragon.shared.itemIcon($0) }
                urls += [theirs.runes?.keystone].compactMap { $0 }.map { DataDragon.shared.runeIcon($0) }
                urls += (theirs.spells?.ids ?? []).map { DataDragon.shared.spellIcon(DataDragon.shared.spell($0)) }
            }
        }

        // Situational items: the options for each threat.
        if let mine = monitor.myChampionId, let meta = store.champion(mine, monitor.myPosition, monitor.gameMode)?.value {
            var types: [Int: DamageType] = [:]
            for key in monitor.enemyChampions { if let type = store.champion(key, nil, monitor.gameMode, sample: .other)?.value?.damageType { types[key] = type } }
            let threats = SituationalItems.threats(enemies: monitor.enemyChampions, meta: meta, damageTypes: types)
            urls += threats.flatMap(\.options).map { DataDragon.shared.itemIcon($0.item) }
        }

        // Top players' builds: the sample players' items and runes.
        if scene == "probuilds" {
            let region = AppSettings.shared.proBuildsRegion
            await ProBuildsStore.shared.ensure(monitor.myChampionId, region: region)
            for build in ProBuildsStore.shared.builds(monitor.myChampionId, region: region)?.value ?? [] {
                urls += build.items.map { DataDragon.shared.itemIcon($0) }
                urls += [build.keystone, build.primaryTree, build.secondaryTree].compactMap { $0 }.map { DataDragon.shared.runeIcon($0) }
            }
        }

        let warm = Set(urls.compactMap { $0 })
        await withTaskGroup(of: Void.self) { group in
            for url in warm { group.addTask { _ = await ImageCache.shared.image(for: url) } }
        }
    }
}
