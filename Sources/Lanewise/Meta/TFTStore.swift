import Foundation
import Observation

/// Loads what the TFT Comps screen shows, when that screen opens and not before: OP.GG's meta comps and item
/// recipes, and Riot's names and icons for them. All of it is public and the same for everyone; nothing about the
/// player or a game is sent, and no TFT game is ever read.
@Observable @MainActor
final class TFTStore {
    static let shared = TFTStore()

    private(set) var decks: MetaLoad<[TFTDeck]>?
    private(set) var recipes: MetaLoad<TFTRecipes>?
    private(set) var statics = TFTStatic()
    /// Games behind OP.GG's statistics.
    private(set) var sampleGames: Int?

    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var failedAt: Date?
    @ObservationIgnored private var loading = false
    private static let maxAge: TimeInterval = 6 * 3600
    private static let retryAfter: TimeInterval = 120

    /// Loads everything, or refreshes it when it is six hours old. A failed load is tried again after two minutes.
    func ensure() async {
        guard !loading else { return }
        if let loadedAt, Date().timeIntervalSince(loadedAt) < Self.maxAge, decks?.value != nil { return }
        if let failedAt, Date().timeIntervalSince(failedAt) < Self.retryAfter { return }
        loading = true
        defer { loading = false }
        if decks?.value == nil { decks = .loading }
        if recipes?.value == nil { recipes = .loading }

        // The patch number comes with the League data.
        await DataDragon.shared.load()
        let patch = DataDragon.shared.version
        if statics.patch != patch || statics.isEmpty {
            let loaded = await Self.loadStatics(patch: patch)
            if !loaded.isEmpty { statics = loaded }
        }

        do {
            let data = try await OPGGClient.shared.call(tool: "tft_list_meta_decks", arguments: [:])
            let parsed = try Self.parseDecks(data)
            decks = .loaded(parsed.decks)
            sampleGames = parsed.games
            loadedAt = Date()
            failedAt = nil
        } catch is CancellationError {
            if decks?.value == nil { decks = nil }
        } catch {
            // Comps that loaded earlier stay up.
            if decks?.value == nil { decks = .failed(error.localizedDescription) }
            failedAt = Date()
        }

        do {
            let data = try await OPGGClient.shared.call(tool: "tft_list_item_combinations", arguments: ["lang": "en_US"])
            recipes = .loaded(try Self.parseRecipes(data))
        } catch is CancellationError {
            if recipes?.value == nil { recipes = nil }
        } catch {
            if recipes?.value == nil { recipes = .failed(error.localizedDescription) }
        }
    }

    // MARK: - Parsing

    /// The comps, best tier first and the better average placement first within a tier.
    static func parseDecks(_ data: Data) throws -> (decks: [TFTDeck], games: Int?) {
        guard let response = try? JSONDecoder().decode(TFTDecksResponse.self, from: data), let list = response.data else {
            throw OPGGClient.OPGGError.badResponse
        }
        let decks = list.compactMap(\.value).compactMap(TFTDeck.init).sorted { first, second in
            let firstRank = TFTDeck.tierRank(first.tier)
            let secondRank = TFTDeck.tierRank(second.tier)
            if firstRank != secondRank { return firstRank < secondRank }
            return (first.avgPlacement ?? 9) < (second.avgPlacement ?? 9)
        }
        return (decks, response.metadata?.gameStatCounts)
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
            if let kept = StaticDataCache.read(name, patch: patch) {
                contents[name] = kept
            } else if let url = URL(string: "\(TFTStatic.base)/cdn/\(patch)/data/en_US/\(name)") {
                var request = URLRequest(url: url)
                request.timeoutInterval = 15
                if let (data, response) = try? await URLSession.shared.data(for: request),
                   (response as? HTTPURLResponse)?.statusCode == 200 {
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
