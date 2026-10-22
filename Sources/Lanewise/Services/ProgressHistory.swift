import Foundation
import Observation

/// Loads as much of the signed-in player's match history as the Champion Pool and Progress screens need,
/// a page at a time, and only when one of them is on screen.
@MainActor
enum ProgressHistory {
    /// Pages beyond the first that one call will ask for (the pool needs 3 pages in all).
    private static let extraPages = 2

    /// A list refreshed this recently isn't fetched again, so the sections that start together (and a quick reopen)
    /// share one request.
    private static let freshFor: TimeInterval = 60

    /// Brings `store` up to `count` games, or to the end of the history. Waits for a load already under way
    /// (the Progress screen's sections start together) instead of skipping its page.
    static func load(_ store: MatchHistoryStore, atLeast count: Int) async {
        await idle(store)
        // The first visit loads from the start; later ones only add what's new, so the details already read stay.
        if store.games.isEmpty { await store.refreshIfNeeded() } else if !store.isFresh(within: freshFor) { await store.refreshLatest() }
        var pages = 0
        while store.games.count < count, !store.reachedEnd, pages < extraPages, !Task.isCancelled {
            await idle(store)
            guard store.games.count < count, !store.reachedEnd else { break }
            let before = store.games.count
            await store.loadMore()
            pages += 1
            if store.games.count == before && !store.isLoading { break }  // an error, or nothing more to load
        }
    }

    /// Returns once the store isn't loading, woken by the change itself rather than by polling.
    private static func idle(_ store: MatchHistoryStore) async {
        while store.isLoading, !Task.isCancelled {
            await withCheckedContinuation { continuation in
                withObservationTracking { _ = store.isLoading } onChange: { continuation.resume() }
            }
        }
    }
}
