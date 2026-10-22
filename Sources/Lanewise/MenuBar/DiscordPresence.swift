import Foundation
import Observation

/// Where an activity goes. The real one is `DiscordIPC`; the `discord-test` scene swaps in one that records.
protocol DiscordTransport: AnyObject {
    /// The activity object as JSON, or nil to clear the presence.
    func setActivity(_ activity: Data?)
    func disconnect()
}

extension DiscordIPC: DiscordTransport {}

/// Shows your champion, mode and game time as Discord Rich Presence through the local Discord app.
/// It acts only on game phase changes (no timers, no polling) and only while the setting is on:
/// champ select says so, a game shows the champion and mode with a clock Discord counts up itself,
/// and everything else clears the presence. It never shows a rank, a Riot ID or another player.
/// Phase changes in a preview are ignored. Nothing is connected until the first activity, and a Discord
/// that isn't running is simply tried again on the next phase change. A game that was already running when
/// Lanewise connected is shown without its champion and clock, and gets them once, when its live data arrives.
@MainActor
final class DiscordPresence {
    static let shared: DiscordPresence = {
        let presence = DiscordPresence()
        presence.watchSetting()
        return presence
    }()

    /// The Discord application's client ID (public, not a secret).
    static let clientID = "1562660565028184064"
    static var isConfigured: Bool { !clientID.isEmpty }
    /// Asset key of the app icon in the Discord application, shown as the small image.
    nonisolated static let smallImage = "lanewise"

    struct Activity: Equatable {
        var details: String
        var state: String?
        /// Unix seconds when the game began; Discord counts up from it.
        var start: Int?
        var largeImage: String?
        var largeText: String?

        var json: Data {
            var object: [String: Any] = ["details": details]
            if let state { object["state"] = state }
            if let start { object["timestamps"] = ["start": start] }
            var assets: [String: String] = ["small_image": DiscordPresence.smallImage, "small_text": "Lanewise"]
            if let largeImage { assets["large_image"] = largeImage }
            if let largeText { assets["large_text"] = largeText }
            object["assets"] = assets
            return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        }
    }

    /// What the presence is built from.
    struct Context {
        var phase: GamePhase
        var champion: Int?
        var queueId: Int?
        var queueName: String?
        /// When the game began, if known.
        var start: Date?
    }

    /// What the game monitor knows about the running game.
    struct GameInfo {
        var champion: Int?
        var queueId: Int?
        var queueName: String?
        /// Game seconds, once live data is in.
        var clock: TimeInterval?
    }

    private let transport: DiscordTransport
    private let isEnabled: @MainActor () -> Bool
    private let isPreview: @MainActor () -> Bool
    private let gameInfo: @MainActor () -> GameInfo
    private var phase = GamePhase.idle
    /// Your champion, taken when champ select ends (the lobby still describes the last game until this one's teams arrive).
    private var champion: Int?
    private var gameStartedAt: Date?
    /// The activity that is up in Discord, if any.
    private var shown: Activity?
    /// The socket may be open.
    private var connected = false

    /// The defaults are the real thing; the `discord-test` scene passes a recording transport and stand-ins for the checks.
    init(transport: DiscordTransport? = nil, isEnabled: (@MainActor () -> Bool)? = nil, isPreview: (@MainActor () -> Bool)? = nil,
         gameInfo: (@MainActor () -> GameInfo)? = nil) {
        self.transport = transport ?? DiscordIPC(clientID: Self.clientID)
        self.isEnabled = isEnabled ?? { Self.isConfigured && AppSettings.shared.discordStatus }
        self.isPreview = isPreview ?? { GameMonitor.shared.status == .demo }
        self.gameInfo = gameInfo ?? {
            let monitor = GameMonitor.shared
            return GameInfo(champion: monitor.myChampionId, queueId: monitor.queueId, queueName: monitor.queueName,
                            clock: monitor.live == nil ? nil : monitor.estimatedGameTime())
        }
    }

    /// Called on every game phase change.
    func update(phase newPhase: GamePhase) {
        let previous = phase
        phase = newPhase
        remember(from: previous)
        refresh(previous: previous)
    }

    /// The setting changed: show or take down the presence now rather than at the next phase change.
    func settingChanged() {
        refresh(previous: phase)
    }

    /// The monitor got the first live data of a game. One that was already running when Lanewise connected was sent
    /// without a champion or clock; this sends them, and does nothing when the activity would be the same.
    func liveDataArrived() {
        guard phase == .inProgress || phase == .reconnect else { return }
        refresh(previous: phase, onlyIfChanged: true)
    }

    private func watchSetting() {
        withObservationTracking {
            _ = AppSettings.shared.discordStatus
        } onChange: { [weak self] in
            // (onChange runs just before the new value lands; the task runs after it.)
            Task { @MainActor in
                self?.settingChanged()
                self?.watchSetting()
            }
        }
    }

    // MARK: - Deciding what to show

    private func remember(from previous: GamePhase) {
        switch phase {
        case .champSelect, .lobby, .matchmaking, .readyCheck, .waitingForStats, .preEndOfGame, .endOfGame:
            champion = nil
            gameStartedAt = nil
        case .gameStart where !previous.isInGame:
            gameStartedAt = nil
            champion = previous == .champSelect ? GameMonitor.shared.champSelect.first(where: \.isLocalPlayer)?.championId : nil
        default:
            break
        }
    }

    private func refresh(previous: GamePhase, onlyIfChanged: Bool = false) {
        guard isEnabled() else {
            stop()
            return
        }
        guard !isPreview(), let activity = Self.activity(context(previous: previous)) else {
            clear()
            return
        }
        if onlyIfChanged, activity == shown { return }
        transport.setActivity(activity.json)
        shown = activity
        connected = true
    }

    private func context(previous: GamePhase) -> Context {
        let known = gameInfo()
        var start: Date?
        if phase == .inProgress || phase == .reconnect {
            if gameStartedAt == nil {
                // Read lazily: the clock is only known once live data has arrived. Straight from the loading screen
                // the game is at 0:00; launching mid-game leaves it unknown until `liveDataArrived`.
                if let clock = known.clock {
                    gameStartedAt = Date().addingTimeInterval(-clock)
                } else if previous == .gameStart {
                    gameStartedAt = Date()
                }
            }
            start = gameStartedAt
        }
        return Context(phase: phase, champion: champion ?? known.champion, queueId: known.queueId,
                       queueName: known.queueName, start: start)
    }

    private func clear() {
        guard shown != nil else { return }
        shown = nil
        transport.setActivity(nil)
    }

    /// Turned off (or not configured): clear the presence and let go of the socket.
    private func stop() {
        clear()
        guard connected else { return }
        connected = false
        transport.disconnect()
    }

    // MARK: - What Discord shows

    /// nil means nothing to show (clear the presence).
    static func activity(_ context: Context) -> Activity? {
        switch context.phase {
        case .champSelect:
            return Activity(details: "In champ select")
        case .gameStart, .inProgress, .reconnect:
            let loading = context.phase == .gameStart
            let champion = DataDragon.shared.champion(context.champion)
            let mode = modeName(queueId: context.queueId, queueName: context.queueName)
            var activity: Activity
            if let champion {
                activity = Activity(details: [champion.name, mode].compactMap { $0 }.joined(separator: " · "),
                                    state: loading ? "Loading screen" : "In game")
                activity.largeImage = DataDragon.shared.championIcon(champion.key)?.absoluteString
                activity.largeText = champion.name
            } else {
                activity = Activity(details: loading ? "Loading screen" : "In game", state: mode)
            }
            if !loading, let start = context.start { activity.start = Int(start.timeIntervalSince1970) }
            return activity
        default:
            return nil
        }
    }

    private static func modeName(queueId: Int?, queueName: String?) -> String? {
        let known = QueueNames.name(queueId, mode: nil)
        return known != "Game" ? known : queueName.nonEmpty
    }
}
