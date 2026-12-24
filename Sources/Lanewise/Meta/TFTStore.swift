import Foundation
import Observation

/// Loads what the TFT Comps screen shows, when that screen opens and not before: OP.GG's meta comps and item
/// recipes, and Riot's names and icons for them; then, for a unit or an item that is opened, OP.GG's item statistics
/// for it (the unit's or item's id is all that request carries), and for a comp that is opened, MetaTFT's board for it.
/// All of it is public and the same for everyone;
/// nothing about the player or a game is sent, and no TFT game is ever read.
@Observable @MainActor
final class TFTStore {
    static let shared = TFTStore()

    private(set) var decks: MetaLoad<[TFTDeck]>?
    private(set) var recipes: MetaLoad<TFTRecipes>?
    private(set) var statics = TFTStatic()
    /// Games behind OP.GG's statistics.
    private(set) var sampleGames: Int?
    /// The TFT patch the comps are from ("19.2b").
    private(set) var patch: String?
    /// The patch of the comps and the one MetaTFT says is live. When either changes, a new patch is out, and
    /// everything that was opened before is asked for again.
    private(set) var edition = ""
    /// The item builds of the units that have been opened, by unit key.
    private(set) var unitBuilds: [String: MetaLoad<TFTUnitBuilds>] = [:]
    /// The units that hold the items that have been opened, by item id.
    private(set) var itemHolders: [String: MetaLoad<[TFTItemHolder]>] = [:]
    /// MetaTFT's hexes and earlier boards for the comps that have been opened, by comp id; nil inside `loaded` when
    /// MetaTFT has no comp that is close enough.
    private(set) var layouts: [String: MetaLoad<TFTLayout?>] = [:]
    /// A load of the comps, recipes and names is under way.
    private(set) var isLoading = false

    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var failedAt: Date?
    /// When OP.GG was last asked for a patch it didn't have yet.
    @ObservationIgnored private var askedForPatchAt: Date?
    @ObservationIgnored private var detailLoadedAt: [String: Date] = [:]
    @ObservationIgnored private var detailTasks: [String: Task<Void, Never>] = [:]
    private static let maxAge: TimeInterval = 6 * 3600
    static let retryAfter: TimeInterval = 120
    /// How often an open screen looks for a new patch.
    let patchCheck: TimeInterval
    @ObservationIgnored private let opgg: OPGGClient
    @ObservationIgnored private let metaTFT: MetaTFTClient

    init(opgg: OPGGClient = .shared, metaTFT: MetaTFTClient = .shared, patchCheck: TimeInterval = 600) {
        self.opgg = opgg
        self.metaTFT = metaTFT
        self.patchCheck = patchCheck
    }

    /// The comps, the recipes and every name and icon are here. Until then the screen keeps trying.
    var isComplete: Bool { decks?.value != nil && recipes?.value != nil && statics.isComplete }

    /// Loads what is missing, and refreshes everything when it is six hours old or a new patch is out. After a load that left something
    /// out, the next one waits two minutes unless it is forced (the Try Again button).
    func ensure(force: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        if decks?.value == nil { decks = .loading }
        if recipes?.value == nil { recipes = .loading }
        let live = await metaTFT.livePatch()
        // OP.GG can be a while behind on patch day: it is asked for the new patch every ten minutes, not all the time.
        let asked: Bool = askedForPatchAt.map { Date().timeIntervalSince($0) < patchCheck } ?? false
        let isBehind: Bool = live != nil && patch != nil && live != patch && !asked
        let fresh: Bool = !isBehind && (loadedAt.map { Date().timeIntervalSince($0) < Self.maxAge } ?? false)
        if !force {
            if fresh, isComplete {
                startEdition(live: live)
                return
            }
            if let failedAt, Date().timeIntervalSince(failedAt) < Self.retryAfter { return }
        }
        var cancelled = false

        // Riot's files go by League's patch number, which comes with the League data.
        await DataDragon.shared.load()
        let league = DataDragon.shared.version
        if statics.patch != league || !statics.isComplete {
            let loaded = await Self.loadStatics(patch: league)
            if statics.patch == league {
                // Keep what was here and take what was missing (one of the three files can fail on its own).
                statics = statics.filled(from: loaded)
            } else if !loaded.isEmpty {
                statics = loaded
            }
        }

        if !fresh || decks?.value == nil {
            do {
                var parsed = try Self.parseDecks(try await askForDecks(.standard))
                if let live, let old = parsed.patch, old != live, !asked {
                    // A kept answer from before the patch: OP.GG may have the new one by now.
                    askedForPatchAt = Date()
                    if let newer = try? Self.parseDecks(try await askForDecks(.upTo(min(60, patchCheck)))) { parsed = newer }
                }
                decks = .loaded(parsed.decks)
                sampleGames = parsed.games
                patch = parsed.patch
                loadedAt = Date()
            } catch is CancellationError {
                cancelled = true
                if decks?.value == nil { decks = nil }
            } catch {
                // Comps that loaded earlier stay up.
                if decks?.value == nil { decks = .failed(error.localizedDescription) }
            }
        }

        startEdition(live: live)

        if !fresh || recipes?.value == nil {
            do {
                let data = try await opgg.call(tool: "tft_list_item_combinations", arguments: ["lang": "en_US"],
                                                            edition: patch ?? "", accepts: OPGGPayload.hasRecipes)
                recipes = .loaded(try Self.parseRecipes(data))
            } catch is CancellationError {
                cancelled = true
                if recipes?.value == nil { recipes = nil }
            } catch {
                if recipes?.value == nil { recipes = .failed(error.localizedDescription) }
            }
        }
        // A load that was cut short (the screen was left) isn't a failure to wait out.
        if !cancelled { failedAt = isComplete ? nil : Date() }
    }

    private func askForDecks(_ cache: OPGGCachePolicy) async throws -> Data {
        try await opgg.call(tool: "tft_list_meta_decks", arguments: [:], cache: cache, accepts: OPGGPayload.hasDecks)
    }

    /// Forgets the builds, holders and boards of the patch before. The open page asks for its own again (`edition`).
    private func startEdition(live: String?) {
        let current = "\(patch ?? "")/\(live ?? "")"
        guard current != edition else { return }
        edition = current
        unitBuilds = [:]
        itemHolders = [:]
        layouts = [:]
        detailLoadedAt = [:]
    }

    // MARK: - A unit's builds, an item's holders

    /// The item builds of one unit, asked for when its page opens. Kept for six hours; a failed load is tried again
    /// the next time it is asked for.
    func ensureBuilds(unit: String) async {
        let edition = edition
        let patch = patch ?? ""
        let key = "unit:\(edition):\(unit)"
        if unitBuilds[unit]?.value != nil, isFresh(key) { return }
        if let running = detailTasks[key] {
            await running.value
            return
        }
        if unitBuilds[unit]?.value == nil { unitBuilds[unit] = .loading }
        // Its own task, so leaving the page doesn't cut the request short for the next visit.
        let task = Task { [weak self, opgg] in
            let result: MetaLoad<TFTUnitBuilds>
            do {
                let data = try await opgg.call(tool: "tft_get_champion_item_build", arguments: ["champion_id": .string(unit)], edition: patch)
                result = .loaded(try TFTStore.parseUnitBuilds(data))
            } catch {
                result = .failed(error.localizedDescription)
            }
            guard let self else { return }
            self.detailTasks[key] = nil
            // A new patch came out meanwhile: this answer is the last one's.
            guard self.edition == edition else { return }
            // Builds that loaded earlier stay up when a refresh fails.
            if result.value != nil || self.unitBuilds[unit]?.value == nil { self.unitBuilds[unit] = result }
            if result.value != nil { self.detailLoadedAt[key] = Date() }
        }
        detailTasks[key] = task
        await task.value
    }

    /// The units that hold one item, asked for when its page opens.
    func ensureHolders(item: String) async {
        let edition = edition
        let patch = patch ?? ""
        let key = "item:\(edition):\(item)"
        if itemHolders[item]?.value != nil, isFresh(key) { return }
        if let running = detailTasks[key] {
            await running.value
            return
        }
        if itemHolders[item]?.value == nil { itemHolders[item] = .loading }
        let task = Task { [weak self, opgg] in
            let result: MetaLoad<[TFTItemHolder]>
            do {
                let data = try await opgg.call(tool: "tft_list_champions_for_item", arguments: ["item_id": .string(item)], edition: patch)
                result = .loaded(try TFTStore.parseHolders(data))
            } catch {
                result = .failed(error.localizedDescription)
            }
            guard let self else { return }
            self.detailTasks[key] = nil
            // A new patch came out meanwhile: this answer is the last one's.
            guard self.edition == edition else { return }
            if result.value != nil || self.itemHolders[item]?.value == nil { self.itemHolders[item] = result }
            if result.value != nil { self.detailLoadedAt[key] = Date() }
        }
        detailTasks[key] = task
        await task.value
    }

    /// Where a comp's units stand and the boards on the way to it, asked for when the comp opens. Kept for six hours;
    /// after a failed load, the next one is when the comp is opened again.
    func ensureLayout(_ deck: TFTDeck) async {
        // OP.GG's own, if it brings them back.
        if deck.final.hasPositions, !deck.earlier.isEmpty { return }
        let edition = edition
        let key = "layout:\(edition):\(deck.id)"
        if layouts[deck.id]?.value != nil, isFresh(key) { return }
        if let running = detailTasks[key] {
            await running.value
            return
        }
        if layouts[deck.id]?.value == nil { layouts[deck.id] = .loading }
        let task = Task { [weak self, metaTFT] in
            let result: MetaLoad<TFTLayout?>
            do {
                if let comp = MetaTFT.match(deck, in: try await metaTFT.comps()) {
                    result = .loaded(try await metaTFT.layout(comp))
                } else {
                    result = .loaded(nil)
                }
            } catch {
                result = .failed(error.localizedDescription)
            }
            guard let self else { return }
            self.detailTasks[key] = nil
            // A new patch came out meanwhile: this answer is the last one's.
            guard self.edition == edition else { return }
            if result.value != nil || self.layouts[deck.id]?.value == nil { self.layouts[deck.id] = result }
            if result.value != nil { self.detailLoadedAt[key] = Date() }
        }
        detailTasks[key] = task
        await task.value
    }

    private func isFresh(_ key: String) -> Bool {
        detailLoadedAt[key].map { Date().timeIntervalSince($0) < Self.maxAge } ?? false
    }

    // MARK: - Parsing

    /// The comps, best tier first and the better average placement first within a tier.
    static func parseDecks(_ data: Data) throws -> (decks: [TFTDeck], games: Int?, patch: String?) {
        guard let response = try? JSONDecoder().decode(TFTDecksResponse.self, from: data), let list = response.data else {
            throw OPGGClient.OPGGError.badResponse
        }
        let decks = list.compactMap(\.value).compactMap(TFTDeck.init).sorted { first, second in
            let firstRank = TFTDeck.tierRank(first.tier)
            let secondRank = TFTDeck.tierRank(second.tier)
            if firstRank != secondRank { return firstRank < secondRank }
            return (first.avgPlacement ?? 9) < (second.avgPlacement ?? 9)
        }
        return (decks, response.metadata?.gameStatCounts, response.metadata?.patch)
    }

    /// A unit's builds. An answer with no rows is a unit OP.GG has nothing on, which reads as an empty list.
    static func parseUnitBuilds(_ data: Data) throws -> TFTUnitBuilds {
        guard let rows = try? JSONDecoder().decode(TFTRows<TFTBuildRow>.self, from: data).rows else {
            throw OPGGClient.OPGGError.badResponse
        }
        return TFTUnitBuilds(rows: rows)
    }

    static func parseHolders(_ data: Data) throws -> [TFTItemHolder] {
        guard let rows = try? JSONDecoder().decode(TFTRows<TFTHolderRow>.self, from: data).rows else {
            throw OPGGClient.OPGGError.badResponse
        }
        return TFTItemHolder.list(rows)
    }

    static func parseRecipes(_ data: Data) throws -> TFTRecipes {
        guard let response = try? JSONDecoder().decode(TFTItemsResponse.self, from: data) else {
            throw OPGGClient.OPGGError.badResponse
        }
        let recipes = TFTRecipes(response)
        guard !recipes.isEmpty else { throw OPGGClient.OPGGError.badResponse }
        return recipes
    }

    // MARK: - Riot's static files

    private static let files = ["tft-champion.json", "tft-item.json", "tft-trait.json"]

    /// Names and icons for a patch: from the copy kept on this Mac, else from Riot's CDN (and then kept).
    static func loadStatics(patch: String) async -> TFTStatic {
        var contents: [String: Data] = [:]
        for name in files {
            // Only a file with entries in it is used and kept: a patch's copy on disk is never asked for again.
            if let kept = StaticDataCache.read(name, patch: patch), !TFTStatic.entries(kept).isEmpty {
                contents[name] = kept
            } else if let url = URL(string: "\(TFTStatic.base)/cdn/\(patch)/data/en_US/\(name)") {
                var request = URLRequest(url: url)
                request.timeoutInterval = 15
                if let (data, response) = try? await URLSession.shared.data(for: request),
                   (response as? HTTPURLResponse)?.statusCode == 200, !TFTStatic.entries(data).isEmpty {
                    contents[name] = data
                    StaticDataCache.write(name, data, patch: patch)
                }
            }
        }
        return statics(champions: contents[files[0]], items: contents[files[1]], traits: contents[files[2]], patch: patch)
    }

    static func statics(champions: Data?, items: Data?, traits: Data?, patch: String) -> TFTStatic {
        var result = TFTStatic()
        result.patch = patch
        result.champions = champions.map { TFTStatic.entries($0, prefersIcon: true) } ?? [:]
        result.items = items.map { TFTStatic.entries($0) } ?? [:]
        result.traits = traits.map { TFTStatic.entries($0) } ?? [:]
        return result
    }
}
