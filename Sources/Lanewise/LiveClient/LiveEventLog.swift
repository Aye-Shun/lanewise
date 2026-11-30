import Foundation
import Observation

/// The one place the Live Client's event feed is accumulated. The game monitor feeds it every
/// snapshot (the existing 2 s poll; there is no loop of its own) and everything that wants kills,
/// objectives or the gold lead over time reads it: objective timers, the post-game timeline.
/// Entries hold champions rather than Riot IDs, so no names reach the files saved at the end.
@Observable @MainActor
final class LiveEventLog {
    static let shared = LiveEventLog()

    struct Entry: Identifiable, Hashable, Codable {
        /// `firstBlood` is a kill: the `ChampionKill` it follows is folded into it.
        enum Kind: String, Codable {
            case championKill, firstBlood, ace, dragon, elder, baron, herald, horde
            case turret, inhibitor, inhibRespawned, gameEnd, bookmark, other
        }

        enum Source: String, Codable { case live, manual }

        /// The feed's EventID; negative for marks and bookmarks made in the app.
        let id: Int
        let kind: Kind
        let source: Source
        /// Game seconds.
        let time: Double
        /// Whether the killer was on your team (for structures, the side that didn't own it); nil if unknown.
        let byAlly: Bool?
        let killerChampion: Int?
        let victimChampion: Int?
        let assisterChampions: [Int]
        let involvesMe: Bool
        let isMyKill: Bool
        let isMyDeath: Bool
        let structure: String?
        /// T1 structures are ORDER's (blue side).
        let structureBlueSide: Bool?
        let dragonType: String?
        let stolen: Bool
        /// Item gold, me minus my lane opponent, and ally team minus enemy team, when the event was seen as it happened.
        let goldLead: Int?
        let teamGoldLead: Int?

        init(id: Int, kind: Kind, source: Source = .live, time: Double, byAlly: Bool? = nil,
             killerChampion: Int? = nil, victimChampion: Int? = nil, assisterChampions: [Int] = [],
             involvesMe: Bool = false, isMyKill: Bool = false, isMyDeath: Bool = false,
             structure: String? = nil, structureBlueSide: Bool? = nil, dragonType: String? = nil,
             stolen: Bool = false, goldLead: Int? = nil, teamGoldLead: Int? = nil) {
            self.id = id
            self.kind = kind
            self.source = source
            self.time = time
            self.byAlly = byAlly
            self.killerChampion = killerChampion
            self.victimChampion = victimChampion
            self.assisterChampions = assisterChampions
            self.involvesMe = involvesMe
            self.isMyKill = isMyKill
            self.isMyDeath = isMyDeath
            self.structure = structure
            self.structureBlueSide = structureBlueSide
            self.dragonType = dragonType
            self.stolen = stolen
            self.goldLead = goldLead
            self.teamGoldLead = teamGoldLead
        }

        func asFirstBlood() -> Entry {
            Entry(id: id, kind: .firstBlood, time: time, byAlly: byAlly, killerChampion: killerChampion,
                  victimChampion: victimChampion, assisterChampions: assisterChampions, involvesMe: involvesMe,
                  isMyKill: isMyKill, isMyDeath: isMyDeath, goldLead: goldLead, teamGoldLead: teamGoldLead)
        }
    }

    /// Item-gold lead at one point of the game (sampled once per game minute).
    struct GoldSample: Codable, Hashable {
        let time: Double
        let lead: Int?
        let teamLead: Int
    }

    private(set) var gameId: Int?
    private(set) var entries: [Entry] = []
    private(set) var goldSamples: [GoldSample] = []

    @ObservationIgnored private var lastEventID = -1
    @ObservationIgnored private var lastGameTime = 0.0
    @ObservationIgnored private var lastSampledMinute = -1
    @ObservationIgnored private var nextManualID = -1
    @ObservationIgnored private var championId: Int?
    @ObservationIgnored private var opponentChampionId: Int?
    @ObservationIgnored private var queueId: Int?
    @ObservationIgnored private var duration = 0.0
    /// Something was added since the game was last finished; stops a dodged or remade loading screen from
    /// saving the previous game again.
    @ObservationIgnored private var unsaved = false

    /// Live entries kept per game; marks and bookmarks always fit.
    private static let maxLiveEntries = 400
    /// An event seen this many seconds after it happened still gets the current gold lead.
    private static let freshness = 8.0

    /// Takes a snapshot of the running game. Events already seen (by EventID) are skipped.
    func ingest(_ live: LiveGameData, gameId: Int?, me: LivePlayer?, opponent: LivePlayer?, allyIsBlue: Bool) {
        let now = live.gameData?.gameTime ?? 0
        // A new game: another id, or a clock that went backwards (the id can still be last game's
        // when the client didn't report the new one in time).
        if now + 5 < lastGameTime {
            reset(gameId: gameId ?? self.gameId)
        } else if let gameId {
            if let known = self.gameId, known != gameId { reset(gameId: gameId) } else if self.gameId == nil { self.gameId = gameId }
        }
        lastGameTime = now
        duration = max(duration, now)
        unsaved = true
        // A snapshot without the active player (or a momentarily missing queue) keeps what was seen before.
        championId = me.flatMap { DataDragon.shared.championKey(live: $0) } ?? championId
        opponentChampionId = opponent.flatMap { DataDragon.shared.championKey(live: $0) } ?? opponentChampionId
        queueId = GameMonitor.shared.queueId ?? queueId

        let newEvents = (live.events?.events ?? []).compactMap(\.value).filter { $0.id > lastEventID }
        let leads = Leads(live: live, me: me, opponent: opponent, allyIsBlue: allyIsBlue)
        var working = entries
        for event in newEvents {
            lastEventID = max(lastEventID, event.id)
            // First blood is announced next to its kill, in either order: one entry, with the kill's details.
            if event.name == "FirstBlood", let index = working.lastIndex(where: { $0.kind == .championKill && abs($0.time - event.time) < 2 }) {
                working[index] = working[index].asFirstBlood()
                continue
            }
            guard working.lazy.filter({ $0.source == .live }).count < Self.maxLiveEntries else { continue }
            let made = entry(for: event, live: live, me: me, allyIsBlue: allyIsBlue,
                             leads: now - event.time <= Self.freshness ? leads : nil)
            if event.name == "ChampionKill",
               let index = working.lastIndex(where: { $0.kind == .firstBlood && $0.victimChampion == nil && abs($0.time - event.time) < 2 }) {
                working[index] = made.asFirstBlood()
                continue
            }
            working.append(made)
        }
        if working != entries { entries = working }

        let minute = Int(now / 60)
        if minute > lastSampledMinute {
            lastSampledMinute = minute
            goldSamples.append(GoldSample(time: now, lead: leads.me, teamLead: leads.team))
        }
    }

    /// ⌃⇧B: a moment to look back at in the timeline. Nothing before the game's live data is in (the loading
    /// screen has no clock, and the log may still be the last game's).
    func addBookmark() {
        guard GameMonitor.shared.live != nil else { return }
        mark(.bookmark, at: GameMonitor.shared.estimatedGameTime())
    }

    /// ⌃⇧D and ⌃⇧N: the same as a click on the Dragon (or Elder Dragon) or Baron row, so a key pressed while a kill
    /// the feed announced is still counting down changes nothing, and pressing it again takes your mark back.
    func toggleObjectiveMark(baron: Bool) {
        let monitor = GameMonitor.shared
        guard monitor.live != nil else { return }
        let now = monitor.estimatedGameTime()
        let timers = ObjectiveTimers.compute(entries, now: now, mode: monitor.gameMode)
        guard let timer = timers.first(where: { baron ? $0.kind == .baron : ($0.kind == .dragon || $0.kind == .elder) }) else { return }
        switch ObjectiveTimers.markAction(for: timer, now: now) {
        case .mark(let kind)?: mark(kind, at: now)
        case .unmark(let id)?: unmark(id)
        case nil: break
        }
    }

    /// Records something you saw, in game seconds (a Dragon or Baron kill, or a bookmark). Returns its id.
    @discardableResult
    func mark(_ kind: Entry.Kind, at time: Double) -> Int {
        let id = nextManualID
        nextManualID -= 1
        let entry = Entry(id: id, kind: kind, source: .manual, time: time)
        entries.insert(entry, at: entries.firstIndex { $0.time > time } ?? entries.endIndex)
        unsaved = true
        return id
    }

    func unmark(_ id: Int) {
        let before = entries.count
        entries.removeAll { $0.id == id && $0.source == .manual }
        if entries.count != before { unsaved = true }
    }

    func timeline() -> GameTimeline? {
        guard let gameId, !entries.isEmpty || !goldSamples.isEmpty else { return nil }
        return GameTimeline(gameId: gameId, recordedAt: Date(), championId: championId,
                            opponentChampionId: opponentChampionId, queueId: queueId, duration: duration,
                            entries: entries, goldSamples: goldSamples)
    }

    /// The game ended or the connection dropped. The timeline is saved on any exit from the game
    /// (a dropped connection included), and overwritten under the same game id if the player reconnects.
    /// Previews are never saved; at a disconnect the status has already left `.connected`. Leaving the game
    /// again without a new snapshot (a dodged loading screen) saves nothing.
    func finishGame() {
        guard unsaved else { return }
        unsaved = false
        guard AppSettings.shared.recordTimeline, GameMonitor.shared.status != .demo, let timeline = timeline() else { return }
        TimelineStore.shared.save(timeline)
    }

    func reset(gameId: Int?) {
        self.gameId = gameId
        if !entries.isEmpty { entries = [] }
        if !goldSamples.isEmpty { goldSamples = [] }
        lastEventID = -1
        lastGameTime = 0
        lastSampledMinute = -1
        nextManualID = -1
        championId = nil
        opponentChampionId = nil
        queueId = nil
        duration = 0
        unsaved = false
    }

    /// A real game's log, kept while a preview uses the shared one.
    private struct Held {
        var gameId: Int?
        var entries: [Entry]
        var goldSamples: [GoldSample]
        var lastEventID: Int
        var lastGameTime: Double
        var lastSampledMinute: Int
        var nextManualID: Int
        var championId: Int?
        var opponentChampionId: Int?
        var queueId: Int?
        var duration: Double
    }

    @ObservationIgnored private var held: Held?

    /// A preview is about to take over the log in the middle of a real game: save what there is (bookmarks and marks
    /// included, as when a connection drops) and keep the log to put back when the preview ends.
    func setAside() {
        finishGame()
        held = Held(gameId: gameId, entries: entries, goldSamples: goldSamples, lastEventID: lastEventID, lastGameTime: lastGameTime,
                    lastSampledMinute: lastSampledMinute, nextManualID: nextManualID, championId: championId,
                    opponentChampionId: opponentChampionId, queueId: queueId, duration: duration)
    }

    /// The preview ended: the real game's log comes back, if one was set aside.
    func putBack() {
        guard let kept = held else { return }
        held = nil
        gameId = kept.gameId
        entries = kept.entries
        goldSamples = kept.goldSamples
        lastEventID = kept.lastEventID
        lastGameTime = kept.lastGameTime
        lastSampledMinute = kept.lastSampledMinute
        nextManualID = kept.nextManualID
        championId = kept.championId
        opponentChampionId = kept.opponentChampionId
        queueId = kept.queueId
        duration = kept.duration
    }

    // MARK: - Reading events

    private struct Leads {
        var me: Int?
        var team: Int

        @MainActor
        init(live: LiveGameData, me: LivePlayer?, opponent: LivePlayer?, allyIsBlue: Bool) {
            if let me, let opponent { self.me = LiveMath.itemGold(me) - LiveMath.itemGold(opponent) }
            let score = LiveMath.score(live, allyIsBlue: allyIsBlue)
            team = score.allyGold - score.enemyGold
        }
    }

    private func entry(for event: LiveEvent, live: LiveGameData, me: LivePlayer?, allyIsBlue: Bool, leads: Leads?) -> Entry {
        let kind: Entry.Kind
        switch event.name {
        case "ChampionKill": kind = .championKill
        case "FirstBlood": kind = .firstBlood
        case "Ace": kind = .ace
        case "DragonKill": kind = event.dragonType?.lowercased() == "elder" ? .elder : .dragon
        case "BaronKill": kind = .baron
        case "HeraldKill": kind = .herald
        case "HordeKill": kind = .horde
        case "TurretKilled": kind = .turret
        case "InhibKilled": kind = .inhibitor
        case "InhibRespawned": kind = .inhibRespawned
        case "GameEnd": kind = .gameEnd
        default: kind = .other
        }

        func player(_ name: String?) -> LivePlayer? {
            name.flatMap { name in live.allPlayers.first { $0.matches(name: name) } }
        }
        func champion(_ player: LivePlayer?) -> Int? { player.flatMap { DataDragon.shared.championKey(live: $0) } }
        func isMe(_ player: LivePlayer?) -> Bool { player != nil && player?.id == me?.id }

        let killer = player(event.killer ?? event.recipient)
        let victim = player(event.victim)
        let assisters = (event.assisters ?? []).compactMap(player)
        let blueSide: Bool? = event.structure.flatMap { structure in
            structure.contains("_T1_") ? true : structure.contains("_T2_") ? false : nil
        }
        let byAlly: Bool?
        if let killer {
            byAlly = killer.isBlueSide == allyIsBlue
        } else if let team = event.acingTeam {
            byAlly = (team == "ORDER") == allyIsBlue
        } else if let result = event.result {
            byAlly = result.lowercased() == "win"
        } else if kind == .turret || kind == .inhibitor, let blueSide {
            byAlly = blueSide != allyIsBlue  // killed by the side that didn't own it
        } else {
            byAlly = nil
        }
        let killerIsMe = isMe(killer)
        let isKill = kind == .championKill || kind == .firstBlood
        return Entry(
            id: event.id, kind: kind, time: event.time, byAlly: byAlly,
            killerChampion: champion(killer), victimChampion: champion(victim),
            assisterChampions: assisters.compactMap(champion),
            involvesMe: killerIsMe || isMe(victim) || assisters.contains { isMe($0) },
            isMyKill: isKill && killerIsMe, isMyDeath: isKill && isMe(victim),
            structure: event.structure, structureBlueSide: blueSide,
            dragonType: event.dragonType, stolen: event.stolen,
            goldLead: leads?.me, teamGoldLead: leads?.team
        )
    }
}
