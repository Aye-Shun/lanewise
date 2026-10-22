import Foundation
import Observation

/// Reads the ten-player details of your last games so the Progress screen can say who you play with. It runs
/// only while that screen is on screen: one request after another, at most `DuoReport.maxGames`, and the
/// details are kept in `MatchHistoryStore` for the session.
@Observable @MainActor
final class DuoStatsStore {
    static let shared = DuoStatsStore()

    enum Phase: Equatable {
        case idle
        /// Reading the details of game `done + 1` of `total` that weren't read yet.
        case reading(done: Int, total: Int)
        case done
    }

    private(set) var phase: Phase = .idle
    /// Counts the calls, so a newer one (the screen reopened, or the account changed) takes over from an older
    /// one that is still winding down.
    @ObservationIgnored private var generation = 0

    func load(history: MatchHistoryStore) async {
        generation += 1
        let mine = generation
        defer { if mine == generation { phase = .done } }

        await ProgressHistory.load(history, atLeast: DuoReport.maxGames)
        if Task.isCancelled || mine != generation { return }
        await refreshFriends()
        if Task.isCancelled || mine != generation { return }

        let games = history.games.filter(DuoReport.eligible).prefix(DuoReport.maxGames)
        let pending = games.filter { history.details[$0.gameId]?.value == nil }
        for (index, game) in pending.enumerated() {
            if Task.isCancelled || mine != generation { return }
            phase = .reading(done: index, total: pending.count)
            await history.loadDetail(game.gameId)
        }
    }

    /// The friends list loads once per connection and stays empty if the chat service wasn't up yet, so
    /// try again when the screen opens (at most every 10 minutes). Without it, anyone you played with
    /// twice still counts.
    private func refreshFriends() async {
        let monitor = GameMonitor.shared
        guard AccountStore.shared.friends == nil, monitor.status == .connected,
              let client = monitor.lcu, let me = monitor.me else { return }
        await AccountStore.shared.refresh([.friends], client: client, me: me, ifOlderThan: 600)
    }
}
