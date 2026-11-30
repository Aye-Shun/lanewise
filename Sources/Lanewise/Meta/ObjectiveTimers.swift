import Foundation

/// One objective's countdown. Times are game seconds.
struct ObjectiveTimer: Identifiable, Hashable {
    enum Kind: Hashable {
        case dragon, elder, baron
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
        /// A kill you marked within this many seconds of one the feed announced is the same kill.
        static let sameKillWindow = 30.0
    }

    /// The Dragon (or Elder) row, the Baron row, then every destroyed inhibitor that's still down, soonest first.
    /// Summoner's Rift only.
    static func compute(_ entries: [LiveEventLog.Entry], now: Double, mode: GameMode) -> [ObjectiveTimer] {
        guard mode.isRift else { return [] }
        return [dragon(entries), baron(entries)] + inhibitors(entries, now: now)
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
        case .inhibitor: return nil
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
