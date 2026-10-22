import Foundation

enum DiscordDiagnostics {
    /// What a transport was asked to do.
    private final class Recorder: DiscordTransport {
        enum Call: Equatable {
            case set(String)
            case clear
            case disconnect
        }

        var calls: [Call] = []

        func setActivity(_ activity: Data?) {
            calls.append(activity.map { .set(String(decoding: $0, as: UTF8.self)) } ?? .clear)
        }

        func disconnect() { calls.append(.disconnect) }
    }

    /// The `discord-test` snapshot scene: prints the frames Rich Presence would send for each phase of the previews, and
    /// checks the rules around them. It never connects to Discord, and it never changes a setting.
    @MainActor
    static func run() async {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        func hex(_ data: Data) -> String { data.prefix(8).map { String(format: "%02x", $0) }.joined(separator: " ") }
        let monitor = GameMonitor.shared
        let pid = ProcessInfo.processInfo.processIdentifier
        let nonce = "00000000-0000-0000-0000-000000000000"
        let now = Date()
        print("discord-test: application \(DiscordPresence.clientID), \(DiscordPresence.isConfigured ? "configured" : "NOT configured"), "
              + "Discord status setting \(AppSettings.shared.discordStatus ? "on" : "off") (nothing is sent while it's off). Frames below, nothing is connected.")

        let hello = DiscordIPC.handshakeFrame(clientID: DiscordPresence.clientID)
        print("handshake            opcode 0, \(hello.count - 8) bytes, header \(hex(hello)): \(String(decoding: hello.dropFirst(8), as: UTF8.self))")

        // The previews: champ select, the loading screen and a game (ranked and ARAM Mayhem), then the post-game screen and idle.
        let champion = monitor.myChampionId
        let started = now.addingTimeInterval(-monitor.estimatedGameTime())
        let steps: [(String, DiscordPresence.Context)] = [
            ("champ select", .init(phase: .champSelect, champion: champion, queueId: 400, queueName: "Normal Draft")),
            ("loading screen", .init(phase: .gameStart, champion: champion, queueId: 420, queueName: "Ranked Solo/Duo")),
            ("in game (ranked)", .init(phase: .inProgress, champion: champion, queueId: 420, queueName: "Ranked Solo/Duo", start: started)),
            ("in game (ARAM Mayhem)", .init(phase: .inProgress, champion: champion, queueId: 2400, queueName: "ARAM: Mayhem", start: started)),
            ("in game, champion unknown", .init(phase: .inProgress, champion: nil, queueId: 420, queueName: nil)),
            ("post game", .init(phase: .endOfGame, champion: champion, queueId: 420, queueName: nil)),
            ("idle", .init(phase: .idle, champion: nil, queueId: nil, queueName: nil)),
        ]
        var printed = ""
        var payloads: [String] = []
        var frames: [Data] = []
        for (name, context) in steps {
            let activity = DiscordPresence.activity(context)
            let payload = DiscordIPC.setActivityPayload(pid: pid, activity: activity?.json, nonce: nonce)
            let frame = DiscordIPC.frame(.frame, payload)
            frames.append(frame)
            let text = String(decoding: payload, as: UTF8.self)
            printed += text
            payloads.append(text)
            print("\(name.padding(toLength: 26, withPad: " ", startingAt: 0)) opcode 1, \(payload.count) bytes, header \(hex(frame)): \(activity == nil ? "clears the presence: " : "")\(text)")
        }

        // The frames read back the way a server would read them.
        var stream = hello
        for frame in frames { stream.append(frame) }
        var buffer = stream
        let parsed = DiscordIPC.takeFrames(from: &buffer)
        let opcodes = parsed?.map { Int($0.opcode.rawValue) } ?? []
        check("framing", parsed?.count == 8 && opcodes == [0] + Array(repeating: 1, count: 7) && buffer.isEmpty,
              "\(parsed?.count ?? 0) frames read back from \(stream.count) bytes, opcodes \(opcodes), \(buffer.count) bytes left over")
        var partial = stream.prefix(hello.count + 5)
        let first = DiscordIPC.takeFrames(from: &partial)
        check("partial frame", first?.count == 1 && partial.count == 5, "\(first?.count ?? 0) frame taken, the 5 bytes of a half-received one kept")
        var junk = Data([9, 0, 0, 0, 1, 0, 0, 0, 0])
        check("bad header", DiscordIPC.takeFrames(from: &junk) == nil, "an unknown opcode is rejected")

        // What the frames say.
        let name = DataDragon.shared.champion(champion)?.name ?? "?"
        let ranked = steps[2].1
        let inGame = DiscordPresence.activity(ranked)
        check("in game", inGame?.details == "\(name) · Ranked Solo/Duo" && inGame?.state == "In game" && inGame?.start == Int(started.timeIntervalSince1970)
                && inGame?.largeImage?.hasSuffix("/img/champion/\(DataDragon.shared.champion(champion)?.id ?? "?").png") == true,
              "details \(inGame?.details ?? "-"), state \(inGame?.state ?? "-"), started \(inGame?.start.map(String.init) ?? "-"), large image \(inGame?.largeImage ?? "-")")
        check("small image", String(decoding: inGame?.json ?? Data(), as: UTF8.self).contains("\"small_image\":\"lanewise\""), "small_image lanewise on every activity")
        check("champ select", DiscordPresence.activity(steps[0].1)?.details == "In champ select" && DiscordPresence.activity(steps[0].1)?.start == nil,
              "details \(DiscordPresence.activity(steps[0].1)?.details ?? "-"), no clock")
        let loading = DiscordPresence.activity(steps[1].1)
        check("loading screen", loading?.state == "Loading screen" && loading?.start == nil, "state \(loading?.state ?? "-"), no clock yet")
        let unknown = DiscordPresence.activity(steps[4].1)
        check("champion unknown", unknown?.details == "In game" && unknown?.largeImage == nil && unknown?.start == nil, "details \(unknown?.details ?? "-"), state \(unknown?.state ?? "-")")
        check("clears", DiscordPresence.activity(steps[5].1) == nil && DiscordPresence.activity(steps[6].1) == nil
                && payloads[5].contains("\"activity\":null") && payloads[6].contains("\"activity\":null"),
              "post game and idle send \"activity\":null")
        // Nothing about anyone else, the rank or the account.
        let others = (monitor.live?.allPlayers ?? []).map(\.championName).filter { $0 != name }
        var leaks = others.filter { printed.contains($0) }
        for secret in [monitor.me?.riotID, monitor.me?.gameName, monitor.me?.puuid, AccountStore.shared.buildRank?.tier.capitalized].compactMap({ $0 }) where printed.contains(secret) {
            leaks.append(secret)
        }
        check("no one else", leaks.isEmpty, "none of \(others.count) other champions, your Riot ID or your rank appears in the activities" + (leaks.isEmpty ? "" : ": \(leaks)"))

        // The phase changes themselves, on a recording transport (the setting and the preview check are stood in for).
        var enabled = true
        var preview = false
        let recorder = Recorder()
        let presence = DiscordPresence(transport: recorder, isEnabled: { enabled }, isPreview: { preview })
        func kinds(_ calls: [Recorder.Call]) -> [String] {
            calls.map { call in
                switch call {
                case .set(let json): json.contains("In champ select") ? "champ select" : json.contains("Loading screen") ? "loading" : json.contains("timestamps") ? "game+clock" : "game"
                case .clear: "clear"
                case .disconnect: "disconnect"
                }
            }
        }
        let phases: [GamePhase] = [.lobby, .matchmaking, .readyCheck, .champSelect, .gameStart, .inProgress, .reconnect, .inProgress, .waitingForStats, .endOfGame, .lobby, .idle]
        for phase in phases { presence.update(phase: phase) }
        let sent = kinds(recorder.calls)
        check("phase changes", sent == ["champ select", "loading", "game+clock", "game+clock", "game+clock", "clear"],
              "\(phases.count) phase changes sent \(sent.joined(separator: ", ")); the lobby, queue and ready check send nothing, and nothing is cleared twice")
        let clocks = recorder.calls.compactMap { call -> Int? in
            guard case .set(let json) = call, let range = json.range(of: "\"start\":") else { return nil }
            return Int(json[range.upperBound...].prefix { $0.isNumber })
        }
        let expected = Int(Date().timeIntervalSince1970 - monitor.estimatedGameTime())
        check("game clock", clocks.count == 3 && Set(clocks).count == 1 && abs((clocks.first ?? 0) - expected) <= 3,
              "start \(clocks.first.map(String.init) ?? "-") on all \(clocks.count) in-game updates, read from the game clock (\(Int(monitor.estimatedGameTime())) s) when the game began")

        recorder.calls = []
        presence.update(phase: .champSelect)
        presence.update(phase: .gameStart)
        enabled = false
        presence.settingChanged()
        presence.update(phase: .inProgress)
        let off = kinds(recorder.calls)
        check("setting off", off == ["champ select", "loading", "clear", "disconnect"],
              "turning it off mid-game sent \(off.joined(separator: ", ")): the presence comes down and the socket is let go at once, and later phases send nothing")
        enabled = true
        presence.settingChanged()
        check("setting on", kinds(Array(recorder.calls.dropFirst(4))) == ["game+clock"], "turning it back on mid-game shows the game at once")

        recorder.calls = []
        preview = true
        for phase: GamePhase in [.champSelect, .gameStart, .inProgress, .endOfGame] { presence.update(phase: phase) }
        check("previews ignored", recorder.calls.isEmpty || kinds(recorder.calls) == ["clear"], "\(recorder.calls.count) calls for the 4 phase changes of a preview (at most the clear of what was up before)")
        check("preview detected", monitor.status == .demo, "the shared presence asks the monitor, which is in \(monitor.status) mode here")
    }
}
