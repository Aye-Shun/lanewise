import Foundation
import Observation

/// Look up any player by Riot ID: their profile through the League client (or OP.GG when League isn't running),
/// plus a match history store of their own.
@Observable @MainActor
final class PlayerLookupStore {
    static let shared = PlayerLookupStore()

    enum State {
        case idle
        case searching(String)
        case found(PlayerProfile)
        case notFound(String)
        case failed(String)
    }

    /// Who answered the last search.
    enum Source: Equatable {
        case client
        case opgg(region: String)
    }

    var query = ""
    /// Snapshots only: look the player up through OP.GG even though the client (or the preview) could answer.
    @ObservationIgnored var forceOPGG = false
    private(set) var state: State = .idle
    private(set) var history: MatchHistoryStore?
    private(set) var source: Source = .client
    /// The esports alias OP.GG lists for the player, if they are a pro.
    private(set) var proName: String?
    private(set) var recent: [String] = UserDefaults.standard.stringArray(forKey: "recentLookups") ?? []
    /// Players pinned with the star, newest first. Kept in the app's settings.
    private var savedFavorites: [String] = UserDefaults.standard.stringArray(forKey: "lookupFavorites") ?? []
    /// A preview's pins: its sample players are never kept.
    private var previewFavorites: [String] = []
    static let maxFavorites = 12

    /// One player of a pasted lobby.
    struct LobbyEntry: Identifiable {
        enum Status {
            case loading
            case found(PlayerProfile)
            case notFound
            case failed(String)
        }

        let riotID: String
        var status: Status = .loading

        var id: String { riotID.lowercased() }
    }

    /// The players of the last pasted lobby, in the order they were pasted; empty when there is none.
    private(set) var lobby: [LobbyEntry] = []
    /// Counts lobby searches, so answers for an older paste are dropped.
    @ObservationIgnored private var lobbyToken = 0
    /// Counts searches, so an answer that arrives after a newer search started (or the field was edited) is dropped.
    @ObservationIgnored private var searchToken = 0

    var foundProfile: PlayerProfile? {
        if case .found(let profile) = state { return profile }
        return nil
    }

    /// Whether a search goes through OP.GG: League isn't running (so the client can't answer), or a snapshot forces it.
    /// The region it asks for is the Player Lookup setting.
    func usesOPGG(_ status: ConnectionStatus) -> Bool {
        status == .searching || forceOPGG
    }

    func search(_ text: String? = nil) async {
        let riotID = (text ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        query = riotID
        searchToken += 1
        let token = searchToken
        guard let hash = riotID.lastIndex(of: "#"), hash != riotID.startIndex, riotID.index(after: hash) != riotID.endIndex else {
            state = .failed("Enter a Riot ID with its tag, like Name#TAG.")
            return
        }
        let name = String(riotID[..<hash])
        let tag = String(riotID[riotID.index(after: hash)...])
        let monitor = GameMonitor.shared
        let viaOPGG = usesOPGG(monitor.status)
        let region = AppSettings.shared.effectiveLookupRegion

        // League isn't running: ask OP.GG, in the chosen region.
        if viaOPGG && monitor.status != .demo {
            if let profile = await lookupOPGG(riotID: riotID, name: name, tag: tag, region: region) {
                remember(profile.riotID ?? riotID)
            }
            return
        }

        state = .searching(riotID)
        source = viaOPGG ? .opgg(region: region) : .client
        proName = nil

        let puuid: String?
        let profile: PlayerProfile?
        switch monitor.status {
        case .demo:
            puuid = DemoData.puuid(forRiotID: riotID)
            profile = puuid.flatMap { DemoData.scenario().profiles[$0] }
        case .connected:
            puuid = await monitor.lookupPUUID(gameName: name, tagLine: tag)
            if let puuid, let client = monitor.lcu {
                profile = try? await ProfileLoader(client: client).load(puuid: puuid)
            } else {
                profile = nil
            }
        case .searching:
            return  // handled above
        }
        guard token == searchToken else { return }  // a newer search started meanwhile
        guard let puuid else {
            state = .notFound(riotID)
            return
        }
        guard let profile else {
            state = .failed("Couldn't load \(riotID) from the League client.")
            return
        }

        let store = MatchHistoryStore(owner: monitor.status == .demo ? "demo" : puuid)
        history = store
        state = .found(profile)
        if monitor.status != .demo { remember(profile.riotID ?? riotID) }  // a preview's sample players aren't kept
        await store.reload()
    }

    /// The OP.GG route: the profile first (so an unknown ID answers fast), then the player's games. Returns the profile
    /// when it was found. Doesn't remember the search; `search` does.
    func lookupOPGG(riotID: String, name: String, tag: String, region: String) async -> PlayerProfile? {
        query = riotID
        searchToken += 1
        let token = searchToken
        state = .searching(riotID)
        source = .opgg(region: region)
        proName = nil
        do {
            let result = try await OPGGLookup.profile(gameName: name, tagLine: tag, region: region)
            guard token == searchToken else { return nil }  // a newer search started meanwhile
            let summoner = result.profile.summoner
            let store = MatchHistoryStore(
                owner: "opgg:\(region):\(result.profile.puuid)",
                source: .opgg(gameName: summoner?.gameName ?? name, tagLine: summoner?.tagLine ?? tag, region: region)
            )
            history = store
            proName = result.proName
            state = .found(result.profile)
            await store.reload()
            return result.profile
        } catch {
            guard token == searchToken else { return nil }
            state = Self.failureState(error, riotID: riotID)
            return nil
        }
    }

    /// An unknown player is "No Player Found"; anything else (no network, OP.GG down) is "Can't Look Up".
    static func failureState(_ error: Error, riotID: String) -> State {
        if case OPGGClient.OPGGError.notFound = error { return .notFound(riotID) }
        return .failed(OPGGLookup.message(for: error))
    }

    // MARK: - Favourites

    var favorites: [String] {
        GameMonitor.shared.status == .demo ? previewFavorites : savedFavorites
    }

    func isFavorite(_ riotID: String) -> Bool {
        favorites.contains { $0.caseInsensitiveCompare(riotID) == .orderedSame }
    }

    /// Pins a player, or unpins one that is pinned. The newest pin comes first; the oldest goes when there are too many.
    func toggleFavorite(_ riotID: String) {
        let updated = Self.toggled(riotID, in: favorites)
        if GameMonitor.shared.status == .demo {
            previewFavorites = updated
        } else {
            savedFavorites = updated
            UserDefaults.standard.set(updated, forKey: "lookupFavorites")
        }
    }

    static func toggled(_ riotID: String, in list: [String]) -> [String] {
        var updated = list
        if let index = updated.firstIndex(where: { $0.caseInsensitiveCompare(riotID) == .orderedSame }) {
            updated.remove(at: index)
        } else {
            updated.insert(riotID, at: 0)
            if updated.count > maxFavorites { updated.removeLast(updated.count - maxFavorites) }
        }
        return updated
    }

    // MARK: - A pasted lobby

    /// Looks up every player of a pasted lobby, one after the other, filling the list in as the answers arrive: through
    /// the League client, or OP.GG (in the chosen region) when League isn't running. Nothing here is remembered.
    func searchLobby(_ riotIDs: [String]) async {
        lobbyToken += 1
        let token = lobbyToken
        lobby = riotIDs.prefix(LobbyPaste.limit).map { LobbyEntry(riotID: $0) }
        let monitor = GameMonitor.shared
        let region = AppSettings.shared.effectiveLookupRegion
        for riotID in lobby.map(\.riotID) {
            guard let hash = riotID.lastIndex(of: "#") else { continue }
            let name = String(riotID[..<hash])
            let tag = String(riotID[riotID.index(after: hash)...])
            let status: LobbyEntry.Status
            switch monitor.status {
            case .demo:
                if let puuid = DemoData.puuid(forRiotID: riotID), let profile = DemoData.scenario().profiles[puuid] {
                    status = .found(profile)
                } else {
                    status = .notFound
                }
            case .connected:
                if let puuid = await monitor.lookupPUUID(gameName: name, tagLine: tag), let client = monitor.lcu {
                    if let profile = try? await ProfileLoader(client: client).load(puuid: puuid) {
                        status = .found(profile)
                    } else {
                        status = .failed("Couldn't load this player from the League client.")
                    }
                } else {
                    status = .notFound
                }
            case .searching:
                do {
                    status = .found(try await OPGGLookup.profile(gameName: name, tagLine: tag, region: region).profile)
                } catch {
                    if case OPGGClient.OPGGError.notFound = error {
                        status = .notFound
                    } else {
                        status = .failed(OPGGLookup.message(for: error))
                    }
                }
            }
            // A newer paste (or Clear) took over meanwhile.
            guard token == lobbyToken else { return }
            if let index = lobby.firstIndex(where: { $0.riotID == riotID }) { lobby[index].status = status }
        }
    }

    func clearLobby() {
        lobbyToken += 1
        lobby = []
    }

    /// Back to an empty screen: a preview ended, and its sample player is nobody to keep showing (or to pin). Answers
    /// still on their way are dropped.
    func reset() {
        searchToken += 1
        clearLobby()
        query = ""
        state = .idle
        history = nil
        source = .client
        proName = nil
        previewFavorites = []
    }

    /// Snapshots only: shows a state without searching.
    func showForPreview(_ state: State, source: Source) {
        self.state = state
        self.source = source
    }

    private func remember(_ riotID: String) {
        recent.removeAll { $0.caseInsensitiveCompare(riotID) == .orderedSame }
        recent.insert(riotID, at: 0)
        recent = Array(recent.prefix(8))
        UserDefaults.standard.set(recent, forKey: "recentLookups")
    }
}
