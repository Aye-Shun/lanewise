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
