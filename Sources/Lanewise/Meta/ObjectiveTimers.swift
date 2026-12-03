import Foundation

/// One objective's countdown. Times are game seconds.
struct ObjectiveTimer: Identifiable, Hashable {
    enum Kind: Hashable {
        case dragon, elder, baron
        /// The Baron pit before Baron: each of these spawns once.
        case voidgrubs, herald
        case inhibitor(structure: String, blueSide: Bool)
    }

    enum Reason: Hashable {
        /// Nothing has been killed yet: the objective's first spawn.
        case firstSpawn
        /// The feed announced the kill; `byAlly` is nil when the killer isn't known.
        case respawn(killedAt: Double, byAlly: Bool?)
        /// A kill you marked yourself (the entry's id in `LiveEventLog`).
        case manual(entryId: Int)
    }

    let kind: Kind
    let readyAt: Double
    let reason: Reason

    var id: Kind { kind }
}

/// When Dragon, Baron and the inhibitors are back, counted from the kills Riot announces to everyone
/// (DragonKill, BaronKill, InhibKilled) and from kills you marked. Times only; nothing here reads the game.
enum ObjectiveTimers {
    /// Spawn and respawn times in seconds, last checked on 2026-10-22 against the League wiki's Dragon pit, Elder
    /// Dragon, Baron Nashor and Inhibitor pages for patch 26.21 (released 2026-10-21; its notes touch none of
    /// them). Season changes move first spawns (Baron's did in 26.01), so look at these again each patch. The
    /// Dragon and Baron rows are the only ones that show a first spawn; if one stops being verifiable, drop it
    /// from `dragon(_:)` / `baron(_:)` rather than show a guess.
    enum Times {
        /// First Dragon at 5:00 (wiki: Dragon pit, 26.21).
        static let dragonFirstSpawn = 300.0
        /// A normal Dragon is back 5 minutes after it dies (wiki: Dragon pit, 26.21).
        static let dragonRespawn = 300.0
        /// After a team's fourth Dragon (the soul) the pit spawns Elder Dragon 6 minutes after that kill, and again
        /// 6 minutes after every Elder (wiki: Dragon pit and Elder Dragon, 26.21; the first Elder timer was put back
        /// to 360 s by the 14.3 hotfix).
        static let elderRespawn = 360.0
        /// Dragons a team needs for its soul.
        static let soulDragons = 4
        /// First Baron at 20:00, it was 25:00 until 26.01 (wiki: Baron Nashor, 26.21).
        static let baronFirstSpawn = 1200.0
        /// Baron is back 6 minutes after it dies (wiki: Baron Nashor, 26.21).
        static let baronRespawn = 360.0
        /// A destroyed inhibitor is back after 5 minutes, unchanged since 4.20 (wiki: Inhibitor, 26.21).
        static let inhibitorRespawn = 300.0
        /// Void Grubs spawn once, at 8:00, and are gone by 14:45 (wiki: Voidgrub camp, checked 2026-12-03 for patch
        /// 26.23; the last change to its timings was 25.09, which moved the spawn from 6:00 and ended the respawn).
        static let voidgrubsSpawn = 480.0
        /// The Rift Herald spawns once, at 15:00, and leaves at 19:45 for Baron (wiki: Rift Herald, checked 2026-12-03
        /// for patch 26.23; 25.09 moved the spawn from 16:00). Atakhan was removed in 26.01, so it has no row.
        static let heraldSpawn = 900.0
        static let heraldDespawn = 1185.0
        /// A kill you marked within this many seconds of one the feed announced is the same kill.
        static let sameKillWindow = 30.0
    }

    /// The Dragon (or Elder) row, the Baron pit's row before Baron (Void Grubs, then the Rift Herald), the Baron row,
    /// then every destroyed inhibitor that's still down, soonest first. Summoner's Rift only.
    static func compute(_ entries: [LiveEventLog.Entry], now: Double, mode: GameMode) -> [ObjectiveTimer] {
        guard mode.isRift else { return [] }
        return [dragon(entries)] + baronPit(entries, now: now) + [baron(entries)] + inhibitors(entries, now: now)
    }

    /// At most one row: Void Grubs until they spawn, then the Rift Herald until it is taken or leaves. Each spawns
    /// once. The feed announces the Herald's kill (HeraldKill). Whether it announces the grubs' isn't confirmed, so
    /// their row only counts down to the spawn and goes at 8:00 rather than claim they are still up.
    private static func baronPit(_ entries: [Entry], now: Double) -> [ObjectiveTimer] {
        if now < Times.voidgrubsSpawn {
            return [ObjectiveTimer(kind: .voidgrubs, readyAt: Times.voidgrubsSpawn, reason: .firstSpawn)]
        }
        let taken = entries.contains { $0.kind == .herald && $0.source == .live }
        if !taken, now < Times.heraldDespawn {
            return [ObjectiveTimer(kind: .herald, readyAt: Times.heraldSpawn, reason: .firstSpawn)]
        }
        return []
    }

    /// What a click on a row, or its hotkey, does.
    enum MarkAction: Equatable {
        /// Record a kill you saw.
        case mark(LiveEventLog.Entry.Kind)
        /// Take back the mark the row is counting down from (the entry's id in `LiveEventLog`).
        case unmark(Int)
    }

    /// Only Dragon, Elder and Baron can be marked, and only once the row says Up: while a kill the feed announced (or
    /// the first spawn) is still counting down there is nothing to have seen. A row counting down from your own mark
    /// takes the mark back.
    static func markAction(for timer: ObjectiveTimer, now: Double) -> MarkAction? {
        let kind: LiveEventLog.Entry.Kind
        switch timer.kind {
        case .dragon: kind = .dragon
        case .elder: kind = .elder
        case .baron: kind = .baron
        // These spawn once and the feed says when the Herald dies: there is nothing to mark.
        case .voidgrubs, .herald, .inhibitor: return nil
        }
        switch timer.reason {
        case .manual(let id): return .unmark(id)
        case .firstSpawn, .respawn: return now >= timer.readyAt ? .mark(kind) : nil
        }
    }

    private typealias Entry = LiveEventLog.Entry

    /// The kills of these kinds in time order. A mark you made is dropped once the feed announces the same kill.
    private static func kills(_ entries: [Entry], _ kinds: Set<Entry.Kind>) -> [Entry] {
        let announced = entries.filter { kinds.contains($0.kind) && $0.source == .live }
        let marked = entries.filter { entry in
            kinds.contains(entry.kind) && entry.source == .manual
                && !announced.contains { abs($0.time - entry.time) <= Times.sameKillWindow }
        }
        return (announced + marked).sorted { $0.time < $1.time }
    }

    private static func reason(_ kill: Entry) -> ObjectiveTimer.Reason {
        kill.source == .manual ? .manual(entryId: kill.id) : .respawn(killedAt: kill.time, byAlly: kill.byAlly)
    }

    private static func dragon(_ entries: [Entry]) -> ObjectiveTimer {
        var ally = 0
        var enemy = 0
        var elderNext = false
        var last: Entry?
        for kill in kills(entries, [.dragon, .elder]) {
            last = kill
            if kill.kind == .elder {
                elderNext = true
            } else if kill.source == .live {
                if kill.byAlly == true { ally += 1 } else if kill.byAlly == false { enemy += 1 }
                elderNext = max(ally, enemy) >= Times.soulDragons
            }
            // A marked Dragon has no team, so it can't count towards a soul; an Elder that was due stays due.
        }
        guard let last else {
            return ObjectiveTimer(kind: .dragon, readyAt: Times.dragonFirstSpawn, reason: .firstSpawn)
        }
        return ObjectiveTimer(kind: elderNext ? .elder : .dragon,
                              readyAt: last.time + (elderNext ? Times.elderRespawn : Times.dragonRespawn),
                              reason: reason(last))
    }

    private static func baron(_ entries: [Entry]) -> ObjectiveTimer {
        guard let last = kills(entries, [.baron]).last else {
            return ObjectiveTimer(kind: .baron, readyAt: Times.baronFirstSpawn, reason: .firstSpawn)
        }
        return ObjectiveTimer(kind: .baron, readyAt: last.time + Times.baronRespawn, reason: reason(last))
    }

    private static func inhibitors(_ entries: [Entry], now: Double) -> [ObjectiveTimer] {
        var down: [String: Entry] = [:]
        for entry in entries.sorted(by: { $0.time < $1.time }) {
            guard let structure = entry.structure else { continue }
            if entry.kind == .inhibitor { down[structure] = entry } else if entry.kind == .inhibRespawned { down[structure] = nil }
        }
        return down.values
            .compactMap { entry -> ObjectiveTimer? in
                guard let structure = entry.structure, let blueSide = entry.structureBlueSide else { return nil }
                let readyAt = entry.time + Times.inhibitorRespawn
                guard readyAt > now else { return nil }
                return ObjectiveTimer(kind: .inhibitor(structure: structure, blueSide: blueSide), readyAt: readyAt,
                                      reason: .respawn(killedAt: entry.time, byAlly: entry.byAlly))
            }
            .sorted { ($0.readyAt, $0.id.sortKey) < ($1.readyAt, $1.id.sortKey) }
    }
}

extension ObjectiveTimer.Kind {
    /// A stable order for rows that are ready at the same moment.
    fileprivate var sortKey: String {
        if case .inhibitor(let structure, _) = self { return structure }
        return ""
    }
}
