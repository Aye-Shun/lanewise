import Foundation
import Observation

/// What the League client knows about the signed-in account that features outside the lobby need:
/// rank (to pick the build tier), champion mastery and ownership (to dim picks you can't play) and
/// the region (for Player Lookup without the client), and who's on the friends list (to spot duo partners).
/// Fetched on connect, and again on entering champ select if it's gone stale (the friends list on connect
/// only); never polled.
@Observable @MainActor
final class AccountStore {
    static let shared = AccountStore()

    private(set) var soloRank: RankInfo?
    private(set) var flexRank: RankInfo?
    /// nil until the client has reported it.
    private(set) var mastery: [Int: MasteryInfo]?
    /// Champions you can play: owned, rented or in the free rotation. nil until reported.
    private(set) var owned: Set<Int>?
    private(set) var freeToPlay: Set<Int> = []
    /// OP.GG region code of this account ("NA", "EUW").
    private(set) var region: String?
    /// PUUIDs of the account's friends, read once on connect. nil until reported, or when the list came back empty
    /// (the chat service may not be up yet), so "no friends known" and "not loaded" read the same.
    private(set) var friends: Set<String>?

    /// The rank builds are tuned to: Solo/Duo, else Flex.
    var buildRank: RankInfo? { soloRank?.isRanked == true ? soloRank : flexRank }

    enum Part: Hashable {
        case rank, mastery, owned, region, friends
    }

    @ObservationIgnored private var loadedAt: [Part: Date] = [:]
    /// The account the values are for.
    @ObservationIgnored private var account: String?

    /// Makes the store this account's. When another account was signed in before, nothing of it is kept, not even
    /// until the new answers arrive: a request that fails (the client is busy right after it starts) would otherwise
    /// leave the last account's rank, champions and mastery in place. Returns whether anything was dropped.
    @discardableResult
    func adopt(account puuid: String) -> Bool {
        let changed = account != nil && account != puuid
        if changed { clear() }
        account = puuid
        return changed
    }

    /// Fetches the given parts, skipping any loaded within `ifOlderThan` seconds. One GET each
    /// (mastery and region try a second endpoint if the first is missing on this client version).
    func refresh(_ parts: Set<Part>, client: LCUClient, me: LCUSummoner, ifOlderThan: TimeInterval = 0) async {
        guard let puuid = me.puuid else { return }
        adopt(account: puuid)
        let due = parts.filter { part in loadedAt[part].map { Date().timeIntervalSince($0) >= ifOlderThan } ?? true }
        guard !due.isEmpty else { return }
        for part in due { loadedAt[part] = Date() }  // also stops a second refresh from re-fetching meanwhile

        await withTaskGroup(of: Void.self) { group in
            if due.contains(.rank) { group.addTask { await self.loadRank(client: client, puuid: puuid) } }
            if due.contains(.mastery) { group.addTask { await self.loadMastery(client: client, me: me, puuid: puuid) } }
            if due.contains(.owned) { group.addTask { await self.loadOwned(client: client) } }
            if due.contains(.region) { group.addTask { await self.loadRegion(client: client) } }
            if due.contains(.friends) { group.addTask { await self.loadFriends(client: client) } }
        }
    }

    /// Whether a champion can be picked; true while ownership is unknown.
    func isPickable(_ champion: Int) -> Bool {
        guard let owned else { return true }
        return owned.contains(champion) || freeToPlay.contains(champion)
    }

    /// Sample account for previews. Settings are left alone: a preview never changes what the app remembers.
    func loadDemo() {
        let profile = DemoData.scenario().profiles["demo-2"]
        soloRank = profile?.solo
        flexRank = profile?.flex
        mastery = profile?.mastery
        freeToPlay = DemoData.freeRotation
        owned = DemoData.ownedChampions.union(DemoData.freeRotation)
        region = DemoData.accountRegion
        friends = [DemoData.duoPartnerPuuid]
    }

    func clear() {
        soloRank = nil
        flexRank = nil
        mastery = nil
        owned = nil
        freeToPlay = []
        region = nil
        friends = nil
        loadedAt = [:]
        account = nil
    }

    // MARK: - Loading

    private func loadRank(client: LCUClient, puuid: String) async {
        guard let stats = await client.fetch("/lol-ranked/v1/ranked-stats/\(puuid)", as: LCURankedStats.self) else {
            loadedAt[.rank] = nil
            return
        }
        soloRank = ProfileLoader.rank(stats, queue: "RANKED_SOLO_5x5")
        flexRank = ProfileLoader.rank(stats, queue: "RANKED_FLEX_SR")
        let tier = buildRank.flatMap { $0.isRanked ? $0.tier : nil } ?? "UNRANKED"
        let settings = AppSettings.shared
        if settings.lastKnownTier != tier { settings.lastKnownTier = tier }
    }

    private func loadMastery(client: LCUClient, me: LCUSummoner, puuid: String) async {
        let loaded = await ProfileLoader(client: client).loadMastery(puuid: puuid, summonerId: me.summonerId)
        if loaded == nil { loadedAt[.mastery] = nil } else { mastery = loaded }
    }

    private func loadOwned(client: LCUClient) async {
        guard let champions = await client.fetch("/lol-champions/v1/owned-champions-minimal", as: [Lossy<LCUOwnedChampion>].self) else {
            loadedAt[.owned] = nil
            return
        }
        let all = champions.compactMap(\.value)
        freeToPlay = Set(all.filter { $0.freeToPlay == true }.compactMap(\.id))
        owned = Set(all.filter {
            $0.ownership?.owned == true || $0.ownership?.rental?.rented == true || $0.freeToPlay == true
        }.compactMap(\.id))
    }

    private func loadFriends(client: LCUClient) async {
        guard let list = await client.fetch("/lol-chat/v1/friends", as: [Lossy<LCUFriend>].self) else {
            friends = nil  // never keep a previous account's list
            loadedAt[.friends] = nil
            return
        }
        let ids = Set(list.compactMap { $0.value?.puuid }.filter { !$0.isEmpty })
        friends = ids.isEmpty ? nil : ids
    }

    private func loadRegion(client: LCUClient) async {
        var code = await client.fetch("/riotclient/region-locale", as: LCURegionLocale.self)?.region
        if code.flatMap(OPGGRegion.from(lcu:)) == nil {
            code = await client.fetch("/lol-platform-config/v1/namespaces/LoginDataPacket/platformId", as: String.self)
        }
        guard let region = code.flatMap(OPGGRegion.from(lcu:))?.rawValue else {
            loadedAt[.region] = nil
            return
        }
        self.region = region
        let settings = AppSettings.shared
        if settings.lastKnownRegion != region { settings.lastKnownRegion = region }
    }
}
