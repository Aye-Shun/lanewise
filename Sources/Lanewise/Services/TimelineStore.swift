import Foundation
import Observation

/// What happened in one game, kept after it ends.
struct GameTimeline: Codable {
    var gameId: Int
    var recordedAt: Date
    var championId: Int?
    var opponentChampionId: Int?
    var queueId: Int?
    /// Game seconds.
    var duration: Double
    var entries: [LiveEventLog.Entry]
    var goldSamples: [LiveEventLog.GoldSample]
}

/// Game timelines on disk: one small JSON file per game in Lanewise's Application Support folder,
/// the newest 50 kept. Nothing is read until a timeline is asked for.
@Observable @MainActor
final class TimelineStore {
    static let shared = TimelineStore()
    static let maxGames = 50

    /// Games that have a saved timeline.
    private(set) var savedGameIds: Set<Int> = []
    @ObservationIgnored private var cache: [Int: GameTimeline] = [:]

    private init() {
        savedGameIds = Set(files().compactMap { Int($0.deletingPathExtension().lastPathComponent) })
    }

    private var directory: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("Lanewise/Timelines", isDirectory: true)
    }

    /// Writes (or overwrites, so a reconnect just rewrites the file) the game's file, then drops
    /// the oldest files beyond the newest 50.
    func save(_ timeline: GameTimeline) {
        guard let directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(timeline) else { return }
        try? data.write(to: directory.appendingPathComponent("\(timeline.gameId).json"), options: .atomic)
        cache[timeline.gameId] = timeline
        savedGameIds.insert(timeline.gameId)
        prune()
    }

    func hasTimeline(for gameId: Int) -> Bool {
        GameMonitor.shared.status == .demo ? timeline(for: gameId) != nil : savedGameIds.contains(gameId)
    }

    /// In a preview this is the sample timeline for a sample game.
    func timeline(for gameId: Int) -> GameTimeline? {
        if GameMonitor.shared.status == .demo {
            return DemoData.history().first { $0.gameId == gameId }.flatMap(DemoData.timeline(for:))
        }
        if let cached = cache[gameId] { return cached }
        guard let directory, savedGameIds.contains(gameId),
              let data = try? Data(contentsOf: directory.appendingPathComponent("\(gameId).json")) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let timeline = try? decoder.decode(GameTimeline.self, from: data)
        cache[gameId] = timeline
        return timeline
    }

    private func files() -> [URL] {
        guard let directory,
              let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return [] }
        return urls.filter { $0.pathExtension == "json" }
    }

    private func prune() {
        let dated = files().map { url in
            (url, (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }
        for (url, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(Self.maxGames) {
            try? FileManager.default.removeItem(at: url)
            if let id = Int(url.deletingPathExtension().lastPathComponent) {
                savedGameIds.remove(id)
                cache[id] = nil
            }
        }
    }
}
