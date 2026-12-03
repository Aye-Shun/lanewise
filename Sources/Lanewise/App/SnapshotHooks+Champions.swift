import Foundation

extension SnapshotHooks {
    /// Champions track: the mid tier list with its top champion open (`champions`), the same page in ARAM
    /// (`champions-aram`), or a search across every role (`champions-search`), with the icons they need.
    static func prepareChampions(_ scene: String) async {
        guard ["champions", "champions-search", "champions-aram"].contains(scene) else { return }
        let navigation = Navigation.shared
        let store = MetaStore.shared
        navigation.championsRole = .mid
        navigation.championsSort = .tier
        navigation.championsQuery = scene == "champions-search" ? "ka" : ""
        navigation.selectedChampion = nil
        let aram = scene == "champions-aram"
        navigation.championsMode = aram ? .aram : .summonersRift

        let rows = TierList.rows(store.laneMeta, position: .mid, sort: .tier, query: navigation.championsQuery) {
            DataDragon.shared.champion($0)?.name
        }
        var urls: [URL?] = rows.map { DataDragon.shared.championIcon($0.champion) }
        if let first = rows.first {
            let mode: GameMode = aram ? .aram : ChampionsView.mode
            let position: MetaPosition? = aram ? nil : first.position
            await store.ensureChampion(first.champion, position, mode)
            if let meta = store.champion(first.champion, position, mode)?.value {
                let sets: [OPItemSet] = [meta.starter, meta.core, meta.boots].compactMap { $0 } + meta.fourth + meta.fifth + meta.sixth
                urls += sets.flatMap(\.items).map { DataDragon.shared.itemIcon($0) }
                let runes: [Int] = (meta.runes?.allPerkIDs ?? []) + [meta.runes?.primaryPageId, meta.runes?.secondaryPageId].compactMap { $0 }
                urls += runes.map { DataDragon.shared.runeIcon($0) }
                urls += (meta.spells?.ids ?? []).map { DataDragon.shared.spellIcon(DataDragon.shared.spell($0)) }
                urls += meta.hardestMatchups.map { DataDragon.shared.championIcon($0.championId) }
                urls += meta.strongAgainst.map { DataDragon.shared.championIcon($0.championId) }
                urls += (meta.synergies?.byRole ?? []).flatMap(\.partners).map { DataDragon.shared.championIcon($0.synergyChampionId) }
            }
        }
        let warm = Set(urls.compactMap { $0 })
        await withTaskGroup(of: Void.self) { group in
            for url in warm { group.addTask { _ = await ImageCache.shared.image(for: url) } }
        }
    }
}
