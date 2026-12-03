import Foundation
import Observation

/// The games of the last weeks as the session features read them: result, LP change and a few
/// numbers. Kept on this Mac in ~/Library/Application Support/Lanewise/session.json (the newest 300)
/// and written only when a game is recorded. `PostGameTracker` feeds it when a game's summary is
/// final; the menu bar session, tilt reminder, challenges and calendar only read it. A preview shows
/// sample games that are never saved.
@Observable @MainActor
final class SessionStore {
    static let shared = SessionStore()
    static let maxGames = 300

    struct Game: Codable, Identifiable, Hashable {
        /// The game's id.
        let id: Int
        let endedAt: Date
        let championId: Int
        let queueId: Int?
        let win: Bool
        let remake: Bool
        /// nil when unknown: unranked, or the LP hadn't updated yet.
        let lpDelta: Int?
        let kills, deaths, assists, cs, durationSec: Int
        let visionScore: Int?
        let damage: Int?
        /// Whose game it was. Games saved before this was kept have none and count for whoever is signed in.
        var puuid: String?

        /// The game is this account's, as far as the log knows.
        func belongs(to account: String?) -> Bool {
            guard let puuid, let account else { return true }
            return puuid == account
        }
    }

    struct Summary {
        let wins, losses: Int
        /// Net LP of the games that reported it; nil when none did.
        let lp: Int?
        /// Wins in a row (+n) or losses in a row (−n), counted from the newest game.
        let streak: Int
    }

    /// Newest first.
    private(set) var games: [Game] = []
    @ObservationIgnored private(set) var isDemo = false
    /// The real games, set aside while a preview shows sample ones.
    @ObservationIgnored private var saved: [Game] = []
    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private let announcesGames: Bool

    /// `fileURL` nil keeps everything in memory; `announcesGames` false leaves the tilt reminder out (diagnostics).
    init(fileURL: URL? = SessionStore.defaultFileURL, announcesGames: Bool = true) {
        self.fileURL = fileURL
        self.announcesGames = announcesGames
        games = load()
    }

    nonisolated static var defaultFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Lanewise/session.json")
    }

    /// When "today" began: 5 AM local, or yesterday's 5 AM before then, so a late night counts as one session.
    nonisolated static func dayStart(at date: Date = Date()) -> Date {
        let calendar = Calendar.current
        let five = calendar.date(bySettingHour: 5, minute: 0, second: 0, of: date) ?? calendar.startOfDay(for: date)
        return date >= five ? five : (calendar.date(byAdding: .day, value: -1, to: five) ?? five)
    }

    var dayStart: Date { Self.dayStart() }

    /// Today's games, newest first, remakes left out.
    var today: [Game] {
        let start = dayStart
        return games.filter { !$0.remake && $0.endedAt >= start }
    }

    var todaySummary: Summary {
        let today = today
        let wins = today.filter(\.win).count
        let known = today.compactMap(\.lpDelta)
        var streak = 0
        if let newest = today.first?.win {
            streak = today.prefix { $0.win == newest }.count * (newest ? 1 : -1)
        }
        return Summary(wins: wins, losses: today.count - wins, lp: known.isEmpty ? nil : known.reduce(0, +), streak: streak)
    }

    /// Adds a game, once per id. A later record that knows the LP change replaces one recorded before the LP
    /// updated; anything else for a known id is ignored.
    func record(_ game: Game) {
        guard !isDemo else { return }
        if let index = games.firstIndex(where: { $0.id == game.id }) {
            guard games[index].lpDelta == nil, game.lpDelta != nil else { return }
            games[index] = game
        } else {
            games.append(game)
            games.sort { $0.endedAt > $1.endedAt }
            if games.count > Self.maxGames { games.removeLast(games.count - Self.maxGames) }
        }
        save()
        if announcesGames { TiltReminder.gameRecorded() }
    }

    /// Sample games for previews. Never saved.
    func loadDemo() {
        if !isDemo { saved = games }
        isDemo = true
        games = DemoData.sessionGames()
    }

    func clearDemo() {
        guard isDemo else { return }
        isDemo = false
        games = saved
        saved = []
    }

    // MARK: - File

    private func load() -> [Game] {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let stored = try? decoder.decode([Lossy<Game>].self, from: data) else {
            // Not a list of games (damaged, or edited by hand): move it aside so the next save() can't replace it.
            if !data.isEmpty { setAside(fileURL) }
            return []
        }
        return stored.compactMap(\.value).sorted { $0.endedAt > $1.endedAt }
    }

    /// session.json.corrupt-<date>, next to the original.
    private func setAside(_ fileURL: URL) {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let aside = fileURL.appendingPathExtension("corrupt-\(stamp)")
        guard (try? FileManager.default.moveItem(at: fileURL, to: aside)) != nil else { return }
        NSLog("Lanewise: %@ couldn't be read; kept as %@", fileURL.lastPathComponent, aside.lastPathComponent)
    }

    private func save() {
        guard let fileURL else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(games) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
