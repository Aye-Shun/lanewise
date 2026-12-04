import Foundation
import Observation

/// An improvement goal, judged game by game over the next five games.
enum ChallengeKind: String, Codable, CaseIterable, Identifiable {
    case deaths, cs6, cs7, cs8, vision, kda, killParticipation, wins

    var id: String { rawValue }

    /// Games a challenge is judged over.
    static let window = 5

    /// Games that have to hit the goal: 3 of the 5, or 2 wins.
    var needed: Int { self == .wins ? 2 : 3 }

    var title: String {
        switch self {
        case .deaths: "4 deaths or fewer"
        case .cs6: "6 CS per minute"
        case .cs7: "7 CS per minute"
        case .cs8: "8 CS per minute"
        case .vision: "1.0 vision per minute"
        case .kda: "KDA of 3"
        case .killParticipation: "50% kill participation"
        case .wins: "Win 2 of 5"
        }
    }

    /// What counts as a hit in one game.
    var rule: String {
        switch self {
        case .deaths: "Die 4 times or fewer in a game"
        case .cs6, .cs7, .cs8: "Farm at least \(threshold) CS per minute (Summoner's Rift)"
        case .vision: "Reach a vision score of 1.0 per minute (Summoner's Rift)"
        case .kda: "Finish with (kills + assists) ÷ deaths of 3 or more"
        case .killParticipation: "Be in at least half of your team's kills"
        case .wins: "Win the game"
        }
    }

    /// What the whole challenge asks.
    var goal: String {
        self == .wins ? "Win \(needed) of your next \(Self.window) games"
            : "Hit it in \(needed) of your next \(Self.window) games"
    }

    var symbol: String {
        switch self {
        case .deaths: "heart"
        case .cs6, .cs7, .cs8: "chart.bar.fill"
        case .vision: "eye"
        case .kda: "scope"
        case .killParticipation: "person.3.fill"
        case .wins: "trophy"
        }
    }

    private var threshold: Int {
        switch self {
        case .cs6: 6
        case .cs7: 7
        case .cs8: 8
        default: 0
        }
    }

    /// Whether the goal only means something on Summoner's Rift (lane farming and wards).
    var riftOnly: Bool {
        switch self {
        case .cs6, .cs7, .cs8, .vision: true
        default: false
        }
    }

    /// Kill participation needs the team's kills, which only the ten-player game details have.
    var needsDetails: Bool { self == .killParticipation }

    /// How one finished game stands against the goal.
    func verdict(_ game: ChallengeGame) -> ChallengeVerdict {
        guard !game.isRemake, !riftOnly || game.onRift else { return .skip }
        let minutes = Double(game.durationSec) / 60
        // Judged on the number as it is shown, so "7.0 CS/min" is never a miss.
        func tenth(_ value: Double) -> Double { (value * 10).rounded() / 10 }
        switch self {
        case .deaths:
            let text = game.deaths == 1 ? "1 death" : "\(game.deaths) deaths"
            return game.deaths <= 4 ? .hit(text) : .miss(text)
        case .cs6, .cs7, .cs8:
            let perMinute = tenth(Double(game.cs) / max(minutes, 1))
            let text = String(format: "%.1f CS/min", perMinute)
            return perMinute >= Double(threshold) ? .hit(text) : .miss(text)
        case .vision:
            guard let vision = game.vision else { return .skip }
            let perMinute = tenth(Double(vision) / max(minutes, 1))
            let text = String(format: "%.1f vision/min", perMinute)
            return perMinute >= 1 ? .hit(text) : .miss(text)
        case .kda:
            let kda = tenth(Double(game.kills + game.assists) / Double(max(game.deaths, 1)))
            let text = String(format: "%.1f KDA", kda)
            return kda >= 3 ? .hit(text) : .miss(text)
        case .killParticipation:
            guard let team = game.teamKills else { return .waiting }
            let share = team > 0 ? Int((Double(game.kills + game.assists) / Double(team) * 100).rounded()) : 0
            return share >= 50 ? .hit("\(share)% KP") : .miss("\(share)% KP")
        case .wins:
            return game.win ? .hit("Win") : .miss("Loss")
        }
    }
}

enum ChallengeVerdict: Equatable {
    case hit(String), miss(String)
    /// A game this goal doesn't count: a remake, or another mode for the Summoner's Rift goals.
    case skip
    /// A game whose details haven't been read yet (kill participation).
    case waiting
}

/// A finished game as the challenges see it. The post-game card and the session games both convert to this.
struct ChallengeGame: Identifiable {
    let id: Int
    let champion: Int
    let endedAt: Date
    let queueId: Int?
    let win: Bool
    let kills, deaths, assists, cs, durationSec: Int
    let vision: Int?
    /// Kills by the player's team, once the game's details are known.
    var teamKills: Int?

    var isRemake: Bool { durationSec < 300 }

    /// Ranked, normal, Swiftplay, Quickplay and Clash games (the queues played on Summoner's Rift).
    private static let riftQueues: Set<Int> = [400, 420, 430, 440, 480, 490, 700]
    var onRift: Bool { queueId.map(Self.riftQueues.contains) ?? false }

    init(_ game: SessionStore.Game, teamKills: Int? = nil) {
        id = game.id
        champion = game.championId
        endedAt = game.endedAt
        queueId = game.queueId
        win = game.win
        kills = game.kills
        deaths = game.deaths
        assists = game.assists
        cs = game.cs
        durationSec = game.remake ? 0 : game.durationSec
        vision = game.visionScore
        self.teamKills = teamKills
    }

    init(_ game: HistoryGame, teamKills: Int? = nil) {
        id = game.gameId
        champion = game.me.championId
        endedAt = game.createdAt.addingTimeInterval(Double(game.durationSeconds))
        queueId = game.queueId
        win = game.me.win
        kills = game.me.kills
        deaths = game.me.deaths
        assists = game.me.assists
        cs = game.me.cs
        durationSec = game.endedInRemake ? 0 : game.durationSeconds
        vision = game.me.vision
        self.teamKills = teamKills
    }

    /// Kills by `puuid`'s team in a game with all ten players.
    static func teamKills(in detail: GameDetail, of puuid: String?) -> Int? {
        guard let puuid, let me = detail.players.first(where: { $0.puuid == puuid }) else { return nil }
        return detail.players.filter { $0.teamId == me.teamId }.reduce(0) { $0 + $1.kills }
    }
}

/// How the games since a challenge started stand against it.
struct ChallengeProgress {
    struct Result: Identifiable, Hashable {
        let id: Int
        let champion: Int
        let endedAt: Date
        let hit: Bool
        let value: String
    }

    enum State { case running, completed, missed }

    let kind: ChallengeKind
    /// The games that count, oldest first, up to the one that settled the challenge.
    let results: [Result]
    /// Games after the start that the goal can't judge until their details are read.
    let waiting: Int
    let state: State

    var hits: Int { results.filter(\.hit).count }
    var gamesLeft: Int { ChallengeKind.window - results.count }

    /// `games` are every finished game, in any order. A challenge ends as soon as it is hit `needed` times,
    /// or can no longer be (the misses leave too few games), or after `window` games.
    init(kind: ChallengeKind, startedAt: Date, games: [ChallengeGame]) {
        var results: [Result] = []
        var waiting = 0
        var hits = 0
        var state = State.running
        for game in games.sorted(by: { $0.endedAt < $1.endedAt }) where game.endedAt > startedAt {
            switch kind.verdict(game) {
            case .skip: continue
            case .waiting:
                waiting += 1
                continue
            case .hit(let value):
                results.append(Result(id: game.id, champion: game.champion, endedAt: game.endedAt, hit: true, value: value))
                hits += 1
            case .miss(let value):
                results.append(Result(id: game.id, champion: game.champion, endedAt: game.endedAt, hit: false, value: value))
            }
            if hits >= kind.needed {
                state = .completed
            } else if hits + (ChallengeKind.window - results.count) < kind.needed {
                state = .missed
            }
            if state != .running { break }
        }
        self.kind = kind
        self.results = results
        self.waiting = waiting
        self.state = state
    }
}

/// The improvement challenge in progress and the ones finished. It keeps only the goal and when it started
/// (the `challenges` key in UserDefaults): how it is going is worked out from `SessionStore`'s games each time,
/// so there is nothing to keep in step with them. A preview shows a sample challenge and saves nothing.
@Observable @MainActor
final class ChallengeStore {
    static let shared = ChallengeStore()
    static let defaultsKey = "challenges"
    static let historyLimit = 20

    struct Active: Codable, Hashable {
        let kind: ChallengeKind
        let startedAt: Date
    }

    struct Finished: Codable, Identifiable, Hashable {
        let kind: ChallengeKind
        let startedAt: Date
        let finishedAt: Date
        let hits: Int
        let played: Int
        let completed: Bool

        var id: String { "\(kind.rawValue)|\(finishedAt.timeIntervalSince1970)" }
    }

    struct Saved: Codable {
        var active: Active?
        var history: [Finished] = []

        init(active: Active? = nil, history: [Finished] = []) {
            self.active = active
            self.history = history
        }

        private enum CodingKeys: String, CodingKey { case active, history }

        /// A goal or result from a newer version that this one doesn't know is dropped, not an error.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            active = (try? container.decode(Lossy<Active>.self, forKey: .active))?.value
            history = ((try? container.decode([Lossy<Finished>].self, forKey: .history)) ?? []).compactMap(\.value)
        }
    }

    private var stored: Saved
    /// The sample challenge, and whichever preview it belongs to (the newest sample game's time is new each preview).
    private var demo: (stamp: Date?, saved: Saved)?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        stored = Self.load(defaults)
    }

    // MARK: - Reading

    private var current: Saved {
        guard SessionStore.shared.isDemo else { return stored }
        let stamp = SessionStore.shared.games.first?.endedAt
        if let demo, demo.stamp == stamp { return demo.saved }
        return DemoData.challenges(games: SessionStore.shared.games)
    }

    var active: Active? { current.active }
    var history: [Finished] { current.history }
    var completedCount: Int { history.filter(\.completed).count }

    /// The finished games, oldest first, as the challenges judge them.
    var games: [ChallengeGame] {
        let history = MatchHistoryStore.shared
        let me = GameMonitor.shared.me?.puuid
        return SessionStore.shared.games.map { game in
            var line = ChallengeGame(game)
            // A goal counts your games on any account, so the team is found by the account that played the game.
            if case .loaded(let detail)? = history.details[game.id] { line.teamKills = ChallengeGame.teamKills(in: detail, of: game.puuid ?? me) }
            return line
        }.reversed()
    }

    func progress() -> ChallengeProgress? {
        active.map { ChallengeProgress(kind: $0.kind, startedAt: $0.startedAt, games: games) }
    }

    // MARK: - Changing

    /// Starts counting from the next game. Replaces a challenge in progress, and files a finished one first.
    func start(_ kind: ChallengeKind, now: Date = Date()) {
        var saved = current
        settle(&saved)
        saved.active = Active(kind: kind, startedAt: now)
        commit(saved)
    }

    /// Files the finished challenge in the history, leaving none active.
    func finish() {
        var saved = current
        settle(&saved)
        commit(saved)
    }

    /// Drops the challenge in progress without a history entry.
    func stop() {
        var saved = current
        saved.active = nil
        commit(saved)
    }

    private func settle(_ saved: inout Saved) {
        guard let active = saved.active else { return }
        let progress = ChallengeProgress(kind: active.kind, startedAt: active.startedAt, games: games)
        guard progress.state != .running else { return }
        // Dated by the game that settled it, not by when it was filed.
        saved.history.insert(Finished(kind: active.kind, startedAt: active.startedAt, finishedAt: progress.results.last?.endedAt ?? Date(),
                                      hits: progress.hits, played: progress.results.count, completed: progress.state == .completed), at: 0)
        if saved.history.count > Self.historyLimit { saved.history.removeLast(saved.history.count - Self.historyLimit) }
        saved.active = nil
    }

    private func commit(_ saved: Saved) {
        if SessionStore.shared.isDemo {
            demo = (SessionStore.shared.games.first?.endedAt, saved)
        } else {
            stored = saved
            guard let data = try? Self.encoder.encode(saved) else { return }
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }

    // MARK: - Storage

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static func load(_ defaults: UserDefaults) -> Saved {
        guard let data = defaults.data(forKey: defaultsKey) else { return Saved() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(Saved.self, from: data)) ?? Saved()
    }
}
