import Foundation
import Observation

/// A player's match history, loaded a page at a time from the League client, plus full
/// ten-player details for games the user opens. `shared` follows the signed-in player; Player
/// Lookup makes its own store for whoever was searched (through OP.GG when League isn't running).
@Observable @MainActor
final class MatchHistoryStore {
    static let shared = MatchHistoryStore()
    static let pageSize = 20

    /// Where the games come from.
    enum Source: Equatable {
        case lcu, demo
        /// OP.GG, for a player looked up without League running: one page of 20 games, no more.
        case opgg(gameName: String, tagLine: String, region: String)
    }

    /// A specific player's PUUID (or "demo"); nil means the signed-in player.
    @ObservationIgnored let fixedOwner: String?
    @ObservationIgnored private let fixedSource: Source?

    /// `source` is only for OP.GG lookups; the client and the preview are told apart by the owner.
    init(owner: String? = nil, source: Source? = nil) {
        fixedOwner = owner
        fixedSource = source
    }

    var source: Source {
        if let fixedSource { return fixedSource }
        return Self.isDemo(fixedOwner ?? currentOwner) ? .demo : .lcu
    }

    /// The signed-in player's own history (not a lookup).
    var isOwn: Bool { fixedOwner == nil }

    /// OP.GG's lists have no vision score.
    var hasVisionScore: Bool {
        if case .opgg = source { return false }
        return true
    }

    private(set) var games: [HistoryGame] = []
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var reachedEnd = false
    private(set) var details: [Int: MetaLoad<GameDetail>] = [:]

    /// Whose history is loaded: a PUUID, or "demo" for the preview.
    @ObservationIgnored private var owner: String?
    @ObservationIgnored private var loadedAt: Date?
    /// What opens each game of an OP.GG lookup again, by game id.
    @ObservationIgnored private var opggReferences: [Int: OPGGLookup.GameRef] = [:]
    /// Callers of `loadPages` waiting for a load that is already running; resumed when it ends.
    @ObservationIgnored private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    private func finishLoading() {
        isLoading = false
        let waiting = idleWaiters
        idleWaiters = []
        for waiter in waiting { waiter.resume() }
    }

    /// Loads (or reloads) when the player changed or the list is a few minutes old, so a game
    /// that just ended shows up without a manual refresh.
    func refreshIfNeeded() async {
        let current = currentOwner
        // An OP.GG lookup is a snapshot: it isn't asked again when you come back to the page.
        if case .opgg = source {
            if current != owner { await reload() }
            return
        }
        guard let current else {
            // League isn't running (your own history only): the games already loaded stay on screen. A preview's sample
            // games go when the preview does.
            if Self.isDemo(owner) { await reload() }
            return
        }
        let stale = loadedAt.map { Date().timeIntervalSince($0) > 120 } ?? true
        if current != owner {
            await reload()
        } else if stale, !Self.isDemo(current) {
            // The same player: add what's new rather than start over, so the pages loaded since (Load More, the 60
            // games the Champion Pool reads) and the game that's open stay as they are.
            if games.isEmpty { await reload() } else { await refreshLatest() }
        }
    }

    func reload() async {
        let current = currentOwner
        // Your own history with League closed: there is nowhere to load from, so what's on screen stays.
        if current == nil, !games.isEmpty, !Self.isDemo(owner) { return }
        games = []
        // A played game never changes, so a refresh for the same player keeps the details already read (grades and
        // timelines don't lose their team facets); a different player starts clean.
        if current != owner { details = [:] }
        reachedEnd = false
        error = nil
        owner = current
        await loadMore()
    }

    /// The list was loaded or refreshed for the current player within the last `seconds`.
    func isFresh(within seconds: TimeInterval) -> Bool {
        owner == currentOwner && loadedAt.map { Date().timeIntervalSince($0) < seconds } == true
    }

    /// Fetches the newest page and merges it in without clearing the list (used after a game).
    func refreshLatest() async {
        guard let owner = currentOwner, owner != "demo", !isLoading else { return }
        if owner != self.owner {
            await reload()
            return
        }
        isLoading = true
        defer { finishLoading() }
        guard let page = try? await GameMonitor.shared.fetchHistory(puuid: owner, begin: 0, count: Self.pageSize) else { return }
        let known = Set(games.map(\.gameId))
        let fresh = page.compactMap { HistoryGame(game: $0, puuid: owner) }.filter { !known.contains($0.gameId) }
        games = (fresh + games).sorted { $0.createdAt > $1.createdAt }
        loadedAt = Date()
    }

    func loadMore() async {
        guard !isLoading, !reachedEnd, let owner else { return }
        isLoading = true
        defer { finishLoading() }

        if Self.isDemo(owner) {
            games = DemoData.history()
            reachedEnd = true
            loadedAt = Date()
            return
        }
        if case .opgg(let gameName, let tagLine, let region) = source {
            do {
                let page = try await OPGGLookup.matches(gameName: gameName, tagLine: tagLine, region: region, limit: Self.pageSize)
                guard owner == self.owner else { return }  // the player changed while loading
                games = page.games
                opggReferences = page.references
                error = nil
            } catch {
                self.error = OPGGLookup.message(for: error)
            }
            reachedEnd = true  // OP.GG's list is one page
            loadedAt = Date()
            return
        }
        do {
            let page = try await GameMonitor.shared.fetchHistory(puuid: owner, begin: games.count, count: Self.pageSize)
            guard owner == self.owner else { return }  // the player changed while loading
            let known = Set(games.map(\.gameId))
            let parsed = page.compactMap { HistoryGame(game: $0, puuid: owner) }.filter { !known.contains($0.gameId) }
            games = (games + parsed).sorted { $0.createdAt > $1.createdAt }
            reachedEnd = page.count < Self.pageSize
            loadedAt = Date()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Loads pages until `pages` of them are in or the history ends, for features that read a longer stretch of games
    /// (the calendar and the skill radar). A page another view is loading right now is waited for, not asked twice.
    func loadPages(_ pages: Int) async {
        while !reachedEnd, games.count < pages * Self.pageSize, !Task.isCancelled {
            if isLoading {
                await withCheckedContinuation { idleWaiters.append($0) }
                continue
            }
            let before = games.count
            await loadMore()
            if games.count == before { return }
        }
    }

    func loadDetail(_ gameId: Int) async {
        if case .loaded? = details[gameId] { return }
        if case .loading? = details[gameId] { return }
        details[gameId] = .loading
        if Self.isDemo(owner) {
            if let game = games.first(where: { $0.gameId == gameId }) {
                details[gameId] = .loaded(DemoData.gameDetail(for: game))
            } else {
                details[gameId] = nil  // not a sample game: don't leave it loading forever
            }
            return
        }
        if case .opgg = source {
            guard let reference = opggReferences[gameId] else {
                details[gameId] = .failed(OPGGLookup.message(for: OPGGClient.OPGGError.badResponse))
                return
            }
            do {
                details[gameId] = .loaded(try await OPGGLookup.gameDetail(reference))
            } catch {
                details[gameId] = .failed(OPGGLookup.message(for: error))
            }
            return
        }
        do {
            details[gameId] = .loaded(GameDetail(game: try await GameMonitor.shared.fetchGame(gameId)))
        } catch {
            details[gameId] = .failed(error.localizedDescription)
        }
    }

    private static func isDemo(_ owner: String?) -> Bool {
        owner == "demo" || owner?.hasPrefix("demo-") == true
    }

    private var currentOwner: String? {
        if let fixedOwner { return fixedOwner }
        let monitor = GameMonitor.shared
        if monitor.status == .demo { return "demo" }
        guard monitor.status == .connected else { return nil }
        return monitor.me?.puuid
    }
}
