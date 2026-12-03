import Foundation

// Sample data for the 1.2 features: runes and events on the live game, bans and owned champions
// in champ select, game timelines, an ARAM Mayhem lobby, and the session.
extension DemoData {
    // MARK: - Live game

    /// Keystone, primary tree and secondary tree per sample player, in the order of `specs`. Garen's
    /// Phase Rush and Kai'Sa's Hail of Blades are deliberately off the usual pages.
    private static let runeIDs: [(keystone: Int, primary: Int, secondary: Int)] = [
        (8010, 8000, 8400),  // Darius
        (8010, 8000, 8100),  // Lee Sin
        (8112, 8100, 8200),  // Ahri
        (8008, 8000, 8100),  // Jinx
        (8439, 8400, 8300),  // Thresh
        (8230, 8200, 8400),  // Garen: Phase Rush
        (8010, 8000, 8100),  // Viego
        (8008, 8000, 8400),  // Yasuo
        (9923, 8100, 8000),  // Kai'Sa: Hail of Blades
        (8439, 8400, 8300),  // Nautilus
    ]

    @MainActor
    static func liveRunes(_ index: Int) -> LiveRunes {
        func rune(_ id: Int) -> LiveRune { LiveRune(id: id, displayName: DataDragon.shared.runeName(id), rawDisplayName: nil) }
        let ids = runeIDs[index]
        return LiveRunes(keystone: rune(ids.keystone), primaryRuneTree: rune(ids.primary), secondaryRuneTree: rune(ids.secondary))
    }

    /// The game feed up to the demo clock (14:32). The next Dragon is about 2:26 away.
    static let liveEvents: [LiveEvent] = [
        LiveEvent(id: 0, name: "GameStart", time: 0),
        LiveEvent(id: 1, name: "MinionsSpawning", time: 65),
        LiveEvent(id: 2, name: "ChampionKill", time: 245, killer: "Moonlit Fox", victim: "Windwall", assisters: ["Insec Pending"]),
        LiveEvent(id: 3, name: "FirstBlood", time: 245, recipient: "Moonlit Fox"),
        LiveEvent(id: 4, name: "DragonKill", time: 372, killer: "Insec Pending", assisters: [], dragonType: "Fire"),
        LiveEvent(id: 5, name: "ChampionKill", time: 388, killer: "Windwall", victim: "Moonlit Fox"),
        LiveEvent(id: 6, name: "TurretKilled", time: 642, killer: "Moonlit Fox", assisters: [], structure: "Turret_T2_C_05_A"),
        LiveEvent(id: 7, name: "DragonKill", time: 718, killer: "Ruined King", assisters: [], dragonType: "Earth"),
        LiveEvent(id: 8, name: "ChampionKill", time: 760, killer: "Moonlit Fox", victim: "Anchor Down"),
    ]

    static func eventList(_ events: [LiveEvent]) -> LiveGameData.EventList {
        LiveGameData.EventList(events: events.map { Lossy($0) })
    }

    // MARK: - Champ select

    /// Champions banned in the sample draft.
    static let bans = [238, 517, 555, 141, 84]

    /// The sample account's champions: the pool above plus a few more. Popular champions outside it
    /// (Hwei, Akali, ...) show up as not owned, unless they are in the free rotation below.
    static let ownedChampions: Set<Int> = Set(championPool).union([
        1, 22, 63, 51, 69, 245, 105, 43, 38, 55, 7, 127, 90, 134, 4, 45, 112, 101, 142, 8, 131, 13, 30, 3, 50,
    ])

    /// Champions in this week's free rotation.
    static let freeRotation: Set<Int> = [777, 711, 893]

    static let accountRegion = "NA"

    /// The sample lobby in an ARAM Mayhem game: no roles, and only the events ARAM has.
    @MainActor
    static func aramMayhemLobby() -> Scenario {
        let base = scenario()
        func unassigned(_ slot: PlayerSlot) -> PlayerSlot {
            var slot = slot
            slot.position = nil
            return slot
        }
        let players = base.live.allPlayers.map { player -> LivePlayer in
            var player = player
            player.position = ""
            return player
        }
        let events = liveEvents.filter { ["GameStart", "ChampionKill", "FirstBlood"].contains($0.name) }
        return Scenario(
            me: base.me,
            lobby: LobbyTeams(blue: base.lobby.blue.map(unassigned), red: base.lobby.red.map(unassigned)),
            profiles: base.profiles,
            live: LiveGameData(activePlayer: base.live.activePlayer, allPlayers: players,
                               gameData: .init(gameMode: "ARAM", gameTime: base.live.gameData?.gameTime),
                               events: eventList(events))
        )
    }

    // MARK: - Session

    /// The id of the newest of today's sample games; the others follow.
    static let todayGameId = 7_100_000

    /// Today's five sample games, newest first: two wins, then three losses (18 LP down and a three-game losing
    /// streak, so the break reminder has something to show). They are spread over the time since 5 AM, so they count
    /// as today at any hour. The sample history starts with the same games.
    static func todayGames(now: Date = Date()) -> [SessionStore.Game] {
        let window = now.timeIntervalSince(SessionStore.dayStart(at: now))
        // Champion, win, LP, kills/deaths/assists, CS, minutes, and how far back in today's window it ended.
        let today: [(champion: Int, win: Bool, lp: Int, kda: (Int, Int, Int), cs: Int, minutes: Int, back: Double)] = [
            (103, false, -18, (3, 8, 5), 171, 27, 0.05),
            (103, false, -20, (2, 7, 4), 188, 31, 0.22),
            (238, false, -19, (6, 9, 3), 204, 33, 0.40),
            (103, true, 19, (9, 3, 8), 236, 29, 0.58),
            (157, true, 20, (11, 4, 6), 219, 26, 0.76),
        ]
        return today.enumerated().map { index, game in
            SessionStore.Game(
                id: todayGameId + index, endedAt: now.addingTimeInterval(-window * game.back), championId: game.champion, queueId: 420,
                win: game.win, remake: false, lpDelta: game.lp, kills: game.kda.0, deaths: game.kda.1, assists: game.kda.2,
                cs: game.cs, durationSec: game.minutes * 60, visionScore: 18 + index * 3, damage: game.minutes * 640
            )
        }
    }

    /// Two ranked games the sample pretends Lanewise never saw, six days back (a day the sample log has no game on),
    /// so the preview shows how the LP graph marks them.
    static func unrecordedRankedGames(now: Date = Date()) -> [Date] {
        let day = SessionStore.dayStart(at: now).addingTimeInterval(-6 * 86400)
        return [day.addingTimeInterval(14 * 3600), day.addingTimeInterval(15 * 3600)]
    }

    /// The sample session, newest first: today's five games, and twenty older ones over the last three weeks.
    static func sessionGames(now: Date = Date()) -> [SessionStore.Game] {
        let dayStart = SessionStore.dayStart(at: now)
        var games = todayGames(now: now)

        var rng = SeededGenerator(seed: 21)
        // Days before today, hours into that day, and the queue (LP is only known for ranked).
        let daysBack = [1, 1, 2, 3, 4, 4, 5, 7, 8, 9, 10, 12, 13, 14, 14, 16, 17, 19, 20, 21]
        let queues = [420, 420, 450, 420, 440, 420, 400, 420, 420, 450, 420, 420, 440, 420, 420, 400, 420, 450, 420, 420]
        for (index, day) in daysBack.enumerated() {
            let win = Double.random(in: 0..<1, using: &rng) < 0.55
            let ranked = queues[index] == 420 || queues[index] == 440
            let minutes = Int.random(in: 22...36, using: &rng)
            let hour = Double(Int.random(in: 3...22, using: &rng))
            games.append(SessionStore.Game(
                id: 7_100_100 + index, endedAt: dayStart.addingTimeInterval(-Double(day) * 86400 + hour * 3600),
                championId: championPool.randomElement(using: &rng) ?? 103, queueId: queues[index], win: win, remake: false,
                lpDelta: ranked ? (win ? Int.random(in: 17...23, using: &rng) : -Int.random(in: 15...21, using: &rng)) : nil,
                kills: Int.random(in: 1...12, using: &rng), deaths: Int.random(in: 1...9, using: &rng),
                assists: Int.random(in: 2...14, using: &rng), cs: minutes * Int.random(in: 4...9, using: &rng),
                durationSec: minutes * 60, visionScore: Int.random(in: 8...40, using: &rng), damage: minutes * Int.random(in: 400...900, using: &rng)
            ))
        }
        return games.sorted { $0.endedAt > $1.endedAt }
    }

    // MARK: - History

    /// The role a sample champion is played in.
    static func position(forChampion champion: Int) -> String {
        switch champion {
        case 266, 122, 86, 875, 887: "TOP"
        case 64, 234, 104: "JUNGLE"
        case 222, 145, 81: "BOTTOM"
        case 412, 89, 111: "UTILITY"
        default: "MIDDLE"
        }
    }

    /// A recorded timeline for each of the newest three sample games, seeded so it never changes:
    /// the gold lead drifts toward the result, with the player's kills and deaths, a few objectives
    /// and one bookmark along the way.
    @MainActor
    static func timeline(for game: HistoryGame) -> GameTimeline? {
        guard history().prefix(3).contains(where: { $0.gameId == game.gameId }) else { return nil }
        var rng = SeededGenerator(seed: UInt64(game.gameId) &* 31)
        let duration = Double(game.durationSeconds)
        let opponent = championPool.filter { $0 != game.me.championId }.randomElement(using: &rng) ?? 157
        var entries: [LiveEventLog.Entry] = []
        var nextID = 0
        func add(_ kind: LiveEventLog.Entry.Kind, at time: Double, byAlly: Bool?, mine: Bool = false, death: Bool = false,
                 structure: String? = nil, dragon: String? = nil) {
            entries.append(LiveEventLog.Entry(
                id: nextID, kind: kind, time: time, byAlly: byAlly,
                killerChampion: mine ? game.me.championId : (death ? opponent : nil),
                victimChampion: death ? game.me.championId : (mine ? opponent : nil),
                involvesMe: mine || death, isMyKill: mine && kind == .championKill, isMyDeath: death,
                structure: structure, structureBlueSide: structure.map { $0.contains("_T1_") }, dragonType: dragon
            ))
            nextID += 1
        }

        func moment() -> Double { Double.random(in: 150...(duration - 60), using: &rng) }
        for _ in 0..<game.me.kills { add(.championKill, at: moment(), byAlly: true, mine: true) }
        for _ in 0..<game.me.deaths { add(.championKill, at: moment(), byAlly: false, death: true) }
        let dragons = ["Fire", "Earth", "Water", "Hextech"]
        for (index, time) in stride(from: 330.0, to: duration - 120, by: 330).enumerated() {
            add(.dragon, at: time + Double.random(in: 0...40, using: &rng), byAlly: Bool.random(using: &rng), dragon: dragons[index % 4])
        }
        for (index, lane) in ["L_03_A", "C_05_A", "R_03_A"].enumerated() {
            let ours = game.me.win
            add(.turret, at: 660 + Double(index) * 120 + Double.random(in: 0...60, using: &rng), byAlly: ours,
                structure: "Turret_\(ours ? "T2" : "T1")_\(lane)")
        }
        if duration > 1500 { add(.baron, at: duration - 300, byAlly: game.me.win) }
        if duration > 1700 { add(.inhibitor, at: duration - 150, byAlly: game.me.win, structure: "Barracks_\(game.me.win ? "T2" : "T1")_C1") }
        entries.append(LiveEventLog.Entry(id: -1, kind: .bookmark, source: .manual, time: duration * 0.45))
        entries.sort { $0.time < $1.time }

        var lead = 0
        var samples: [LiveEventLog.GoldSample] = []
        for minute in 0...Int(duration / 60) {
            lead += Int.random(in: -120...160, using: &rng) + (game.me.win ? 30 : -30)
            samples.append(LiveEventLog.GoldSample(time: Double(minute * 60), lead: lead, teamLead: lead * 3 + Int.random(in: -400...400, using: &rng)))
        }
        return GameTimeline(gameId: game.gameId, recordedAt: game.createdAt.addingTimeInterval(duration), championId: game.me.championId,
                            opponentChampionId: opponent, queueId: game.queueId, duration: duration, entries: entries, goldSamples: samples)
    }
}
