import Foundation
import Observation

struct ChampionInfo: Hashable {
    let key: Int        // numeric id used by the APIs, e.g. 103
    let id: String      // asset id, e.g. "Ahri", "MonkeyKing"
    let name: String    // display name, e.g. "Wukong"
    let tags: [String]  // "Mage", "Tank", ...

    /// OP.GG's name for the champion: the display name in UPPER_SNAKE_CASE, without apostrophes or periods (AHRI,
    /// KAISA, LEE_SIN, DR_MUNDO, WUKONG, NUNU_WILLUMP). For all but a dozen champions that is the asset id in upper
    /// case, which is what this used to send; the lane matchup guide and the champion leaderboard reject the asset id
    /// for those dozen (LEESIN, MONKEYKING, TWISTEDFATE, ...), so their matchup cards and top players' builds failed.
    var opggName: String { Self.opggName(displayName: name) }

    static func opggName(displayName: String) -> String {
        displayName.uppercased()
            .filter { !"'’.".contains($0) }
            .split { !($0.isLetter || $0.isNumber) }
            .joined(separator: "_")
    }
}

struct ItemInfo: Hashable {
    let id: Int
    let name: String
    let total: Int
    /// Cost of the final combine step (total minus components).
    let base: Int
    let from: [Int]
    let tags: [String]
    let onSummonersRift: Bool
}

struct RuneInfo: Hashable {
    let id: Int
    let name: String
    let icon: String
    let shortDesc: String
    let longDesc: String
}

struct RuneTree: Hashable {
    let id: Int
    let name: String
    let icon: String
}

struct SummonerSpellInfo: Hashable {
    let key: Int        // 4
    let id: String      // "SummonerFlash"
    let name: String    // "Flash"
    let cooldown: Double
}

/// Riot's static data CDN: champions, items, runes, summoner spells and image assets.
@Observable @MainActor
final class DataDragon {
    static let shared = DataDragon()

    private static let base = "https://ddragon.leagueoflegends.com"

    private(set) var version = "16.20.1"
    private(set) var champions: [Int: ChampionInfo] = [:]
    private(set) var items: [Int: ItemInfo] = [:]
    private(set) var runes: [Int: RuneInfo] = [:]
    private(set) var runeTrees: [Int: RuneTree] = [:]
    private(set) var spellsByKey: [Int: SummonerSpellInfo] = [:]
    private var spellsByID: [String: SummonerSpellInfo] = [:]
    private var championKeysByNormalizedName: [String: Int] = [:]
    private var isLoaded = false
    /// A load under way; a second caller waits for it instead of starting another.
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var lastAttempt = Date.distantPast
    /// Diagnostics only: read the copy kept on disk and never ask the CDN.
    @ObservationIgnored private let offline: Bool

    private static let retryAfter: TimeInterval = 15

    init(offline: Bool = false) {
        self.offline = offline
    }

    /// Loads the static data, once. It comes from Riot's CDN and is kept on disk (`StaticDataCache`), so a launch
    /// without a connection still has the last patch's champions, items, runes and spells: Lanewise opens at login,
    /// sometimes before the network is up, and without this data there are no names, builds or spell timers.
    func load() async {
        guard !isLoaded else { return }
        if let loading {
            await loading.value
            return
        }
        let task = Task { await self.loadNow() }
        loading = task
        await task.value
        loading = nil
    }

    /// Tries again, without holding the caller up, when the load at launch came back incomplete (no network and
    /// nothing on disk yet). The game monitor calls this on every poll; it asks at most every 15 seconds.
    func retryIfNeeded() {
        guard !isLoaded, loading == nil, Date().timeIntervalSince(lastAttempt) > Self.retryAfter else { return }
        Task { await load() }
    }

    private func loadNow() async {
        lastAttempt = Date()
        // The newest patch, or the one kept on disk when the CDN can't be reached.
        var latest: String?
        if !offline { latest = await Self.fetch("\(Self.base)/api/versions.json", as: [String].self)?.first }
        let patch = latest ?? StaticDataCache.version ?? version
        if patch != version { version = patch }
        async let champFile = Self.file("champion.json", patch: patch, offline: offline, as: ChampionFile.self)
        async let itemFile = Self.file("item.json", patch: patch, offline: offline, as: ItemFile.self)
        async let runeFile = Self.file("runesReforged.json", patch: patch, offline: offline, as: [RuneTreeFile].self)
        async let spellFile = Self.file("summoner.json", patch: patch, offline: offline, as: SpellFile.self)

        if let file = await champFile {
            var byKey: [Int: ChampionInfo] = [:]
            var byName: [String: Int] = [:]
            for entry in file.data.values {
                guard let key = Int(entry.key) else { continue }
                byKey[key] = ChampionInfo(key: key, id: entry.id, name: entry.name, tags: entry.tags ?? [])
                byName[Self.normalize(entry.name)] = key
                byName[Self.normalize(entry.id)] = key
            }
            if byKey != champions { champions = byKey }
            championKeysByNormalizedName = byName
        }
        if let file = await itemFile {
            var parsed: [Int: ItemInfo] = [:]
            for (id, item) in file.data {
                guard let id = Int(id) else { continue }
                parsed[id] = ItemInfo(
                    id: id,
                    name: item.name,
                    total: item.gold.total,
                    base: item.gold.base,
                    from: (item.from ?? []).compactMap(Int.init),
                    tags: item.tags ?? [],
                    onSummonersRift: (item.maps?["11"] ?? false) && (item.gold.purchasable ?? true)
                )
            }
            if parsed != items { items = parsed }
        }
        if let trees = await runeFile {
            var parsedRunes: [Int: RuneInfo] = [:]
            var parsedTrees: [Int: RuneTree] = [:]
            for tree in trees {
                parsedTrees[tree.id] = RuneTree(id: tree.id, name: tree.name, icon: tree.icon)
                for slot in tree.slots {
                    for rune in slot.runes {
                        parsedRunes[rune.id] = RuneInfo(
                            id: rune.id, name: rune.name, icon: rune.icon,
                            shortDesc: Self.stripTags(rune.shortDesc),
                            // Riot appends an italic flavor quote (<i>'...'</i>); keep only the mechanics.
                            longDesc: Self.stripTags(rune.longDesc.replacingOccurrences(
                                of: "<i>'[^<]*'</i>", with: "", options: .regularExpression))
                        )
                    }
                }
            }
            if parsedRunes != runes { runes = parsedRunes }
            if parsedTrees != runeTrees { runeTrees = parsedTrees }
        }
        if let file = await spellFile {
            var byKey: [Int: SummonerSpellInfo] = [:]
            var byID: [String: SummonerSpellInfo] = [:]
            for spell in file.data.values {
                guard let key = Int(spell.key) else { continue }
                let info = SummonerSpellInfo(key: key, id: spell.id, name: spell.name, cooldown: spell.cooldown.first ?? 0)
                byKey[key] = info
                byID[spell.id] = info
            }
            if byKey != spellsByKey { spellsByKey = byKey }
            spellsByID = byID
        }
        isLoaded = !champions.isEmpty && !items.isEmpty && !runes.isEmpty && !spellsByKey.isEmpty
        // Everything is in: this patch is the one to start from next time, and the older ones can go.
        if isLoaded, StaticDataCache.version != patch { StaticDataCache.keepOnly(patch) }
    }

    // MARK: Champions

    func champion(_ key: Int?) -> ChampionInfo? {
        key.flatMap { champions[$0] }
    }

    func champion(named name: String) -> ChampionInfo? {
        championKeysByNormalizedName[Self.normalize(name)].flatMap { champions[$0] }
    }

    func championIcon(_ key: Int?) -> URL? {
        champion(key).flatMap { championIcon(id: $0.id) }
    }

    func championIcon(id: String) -> URL? {
        URL(string: "\(Self.base)/cdn/\(version)/img/champion/\(id).png")
    }

    /// Live Client data reports champions by display name and by a raw localization key
    /// such as `game_character_displayname_MonkeyKing`.
    func championID(live player: LivePlayer) -> String? {
        if let raw = player.rawChampionName, let range = raw.range(of: "displayname_") {
            return String(raw[range.upperBound...])
        }
        return champion(named: player.championName)?.id
    }

    func championKey(live player: LivePlayer) -> Int? {
        guard let id = championID(live: player) else { return nil }
        return championKeysByNormalizedName[Self.normalize(id)]
    }

    // MARK: Items

    func item(_ id: Int) -> ItemInfo? { items[id] }

    func itemIcon(_ id: Int) -> URL? {
        URL(string: "\(Self.base)/cdn/\(version)/img/item/\(id).png")
    }

    /// Total value of an item (including its components), falling back to the live price.
    func value(of item: LiveItem) -> Int {
        (items[item.itemID]?.total ?? item.price ?? 0) * max(item.count ?? 1, 1)
    }

    // MARK: Runes

    func runeIcon(_ id: Int) -> URL? {
        if let rune = runes[id] {
            return URL(string: "\(Self.base)/cdn/img/\(rune.icon)")
        }
        if let tree = runeTrees[id] {
            return URL(string: "\(Self.base)/cdn/img/\(tree.icon)")
        }
        return StatShard.icon(id)
    }

    func runeName(_ id: Int) -> String {
        runes[id]?.name ?? runeTrees[id]?.name ?? StatShard.name(id)
    }

    // MARK: Summoner spells

    func spell(_ key: Int) -> SummonerSpellInfo? { spellsByKey[key] }

    func spell(live: LiveSpell?) -> SummonerSpellInfo? {
        guard let live else { return nil }
        if let id = live.spellID {
            if let hit = spellsByID[id] { return hit }
            // Upgraded variants, e.g. "SummonerTeleportUpgrade" or Smite upgrades.
            if let hit = spellsByID.values.first(where: { id.hasPrefix($0.id) }) { return hit }
        }
        return spellsByKey.values.first { $0.name == live.displayName }
    }

    func spellIcon(_ spell: SummonerSpellInfo?) -> URL? {
        spell.flatMap { URL(string: "\(Self.base)/cdn/\(version)/img/spell/\($0.id).png") }
    }

    // MARK: Profiles

    func profileIcon(_ id: Int?) -> URL? {
        id.flatMap { URL(string: "\(Self.base)/cdn/\(version)/img/profileicon/\($0).png") }
    }

    // MARK: Helpers

    private static func normalize(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func stripTags(_ html: String) -> String {
        html.replacingOccurrences(of: "<br>", with: " ")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func fetch<T: Decodable>(_ url: String, as type: T.Type) async -> T? {
        guard let data = await download(url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// A short timeout: the first poll of the League client waits for this at launch.
    private static func download(_ url: String) async -> Data? {
        guard let url = URL(string: url) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// One data file of a patch. A patch's files never change, so the copy kept on disk is read when there is one
    /// (a launch then asks the CDN for the patch number only); otherwise it is downloaded and kept.
    private static func file<T: Decodable>(_ name: String, patch: String, offline: Bool, as type: T.Type) async -> T? {
        if let kept = StaticDataCache.read(name, patch: patch), let value = try? JSONDecoder().decode(T.self, from: kept) {
            return value
        }
        guard !offline, let data = await download("\(base)/cdn/\(patch)/data/en_US/\(name)"),
              let value = try? JSONDecoder().decode(T.self, from: data) else { return nil }
        StaticDataCache.write(name, data, patch: patch)
        return value
    }

    private struct ChampionFile: Decodable {
        var data: [String: Entry]
        struct Entry: Decodable {
            var id: String
            var key: String
            var name: String
            var tags: [String]?
        }
    }

    private struct ItemFile: Decodable {
        var data: [String: Item]
        struct Item: Decodable {
            var name: String
            var gold: Gold
            var from: [String]?
            var tags: [String]?
            var maps: [String: Bool]?
        }
        struct Gold: Decodable {
            var base: Int
            var total: Int
            var purchasable: Bool?
        }
    }

    private struct RuneTreeFile: Decodable {
        var id: Int
        var name: String
        var icon: String
        var slots: [Slot]
        struct Slot: Decodable { var runes: [Rune] }
        struct Rune: Decodable {
            var id: Int
            var name: String
            var icon: String
            var shortDesc: String
            var longDesc: String
        }
    }

    private struct SpellFile: Decodable {
        var data: [String: Spell]
        struct Spell: Decodable {
            var id: String
            var key: String
            var name: String
            var cooldown: [Double]
        }
    }
}

/// Data Dragon's data files as last downloaded, in Lanewise's caches folder: `ddragon/<patch>/<file>`, and a `current`
/// file that names the patch whose files all loaded. Nothing personal is in them (champions, items, runes, spells).
enum StaticDataCache {
    private static var directory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Lanewise/ddragon", isDirectory: true)
    }

    /// The patch that loaded completely last time.
    static var version: String? {
        guard let url = directory?.appendingPathComponent("current"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let patch = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return isPatch(patch) ? patch : nil
    }

    static func read(_ name: String, patch: String) -> Data? {
        guard isPatch(patch), let directory else { return nil }
        return try? Data(contentsOf: directory.appendingPathComponent(patch).appendingPathComponent(name))
    }

    static func write(_ name: String, _ data: Data, patch: String) {
        guard isPatch(patch), let directory else { return }
        let folder = directory.appendingPathComponent(patch, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    /// `patch` loaded completely: it is the one to start from next time, and the other patches' files are removed.
    static func keepOnly(_ patch: String) {
        guard isPatch(patch), let directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? Data(patch.utf8).write(to: directory.appendingPathComponent("current"), options: .atomic)
        let entries = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in entries where url.lastPathComponent != patch && url.lastPathComponent != "current" {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// A patch number is digits and dots ("16.23.1"). It comes from the CDN and names a folder, so nothing else is used.
    private static func isPatch(_ text: String) -> Bool {
        !text.isEmpty && !text.hasPrefix(".") && !text.contains("..") && text.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") }
    }
}

/// Stat shards aren't in Data Dragon's rune file; names and CommunityDragon icons are mapped here.
enum StatShard {
    private static let shards: [Int: (name: String, icon: String)] = [
        5001: ("Health Scaling", "statmodshealthplusicon"),
        5002: ("Armor", "statmodsarmoricon"),
        5003: ("Magic Resist", "statmodsmagicresicon"),
        5005: ("Attack Speed", "statmodsattackspeedicon"),
        5007: ("Ability Haste", "statmodscdrscalingicon"),
        5008: ("Adaptive Force", "statmodsadaptiveforceicon"),
        5010: ("Move Speed", "statmodsmovementspeedicon"),
        5011: ("Health", "statmodshealthscalingicon"),
        5013: ("Tenacity and Slow Resist", "statmodstenacityicon"),
    ]

    static func name(_ id: Int) -> String {
        shards[id]?.name ?? "Shard \(id)"
    }

    static func icon(_ id: Int) -> URL? {
        shards[id].flatMap {
            URL(string: "https://raw.communitydragon.org/latest/plugins/rcp-be-lol-game-data/global/default/v1/perk-images/statmods/\($0.icon).png")
        }
    }
}
