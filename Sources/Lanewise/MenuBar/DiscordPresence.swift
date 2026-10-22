import Foundation

/// Shows your champion, mode and game time as Discord Rich Presence through the local Discord app.
/// Filled in by the menu bar track; until there is a client ID the setting stays hidden and nothing connects.
@MainActor
final class DiscordPresence {
    static let shared = DiscordPresence()
    /// The Discord application's client ID.
    static let clientID = ""
    static var isConfigured: Bool { !clientID.isEmpty }

    /// Called on every game phase change.
    func update(phase: GamePhase) {}
}

enum DiscordDiagnostics {
    /// The `discord-test` snapshot scene.
    @MainActor
    static func run() async {
        print("discord-test: not implemented yet")
    }
}
