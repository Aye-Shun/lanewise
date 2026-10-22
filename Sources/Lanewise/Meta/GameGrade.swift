import Foundation

/// How one game went, from your own numbers: a letter for each of up to six facets, an overall letter and a
/// short title. It grades the play, never the result, so a won game can have a C and a lost one an A.
///
/// Letters come from fixed scales per role (what a typical solo queue game looks like), not from OP.GG: OP.GG
/// publishes a rank average for KDA only, so that is the only comparison with other players. Farming and vision
/// show "—" for rank. Remakes, games under ten minutes and queues other than Summoner's Rift and ARAM aren't graded.
struct GameGrade {
    /// D is the lowest, S the highest.
    enum Letter: Int, Comparable {
        case d, c, b, a, s

        /// A facet's score (0...1) as a letter; the thresholds are also the scale's anchors.
        init(score: Double) {
            switch score {
            case 0.9...: self = .s
            case 0.7...: self = .a
            case 0.5...: self = .b
            case 0.3...: self = .c
            default: self = .d
            }
        }

        var label: String { ["D", "C", "B", "A", "S"][rawValue] }

        static func < (lhs: Letter, rhs: Letter) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    enum Kind: String, CaseIterable, Identifiable {
        case combat, damage, farming, vision, survival, teamplay

        var id: String { rawValue }

        var name: String {
            switch self {
            case .combat: "Combat"
            case .damage: "Damage"
            case .farming: "Farming"
            case .vision: "Vision"
            case .survival: "Survival"
            case .teamplay: "Teamplay"
            }
        }

        /// What the facet's value is, as a short unit.
        var unit: String {
            switch self {
            case .combat: "KDA"
            case .damage: "damage/min"
            case .farming: "CS/min"
            case .vision: "vision/min"
            case .survival: "deaths"
            case .teamplay: "kill participation"
            }
        }

        /// The title for a game this facet carried.
        fileprivate var title: String {
            switch self {
            case .combat: "Slayer"
            case .damage: "Heavy Hitter"
            case .farming: "Farmer"
            case .vision: "Visionary"
            case .survival: "Survivor"
            case .teamplay: "Teamfighter"
            }
        }

        /// How much the facet counts toward the overall letter (before dropping the ones a game doesn't have).
        fileprivate func weight(for role: Role) -> Double {
            if role == .support {
                switch self {
                case .combat: return 0.25
                case .damage: return 0.1
                case .farming: return 0
                case .vision: return 0.25
                case .survival: return 0.2
                case .teamplay: return 0.2
                }
            }
            switch self {
            case .combat: return 0.3
            case .damage: return 0.15
            case .farming: return 0.2
            case .vision: return 0.1
            case .survival: return 0.15
            case .teamplay: return 0.1
            }
        }
    }

    struct Facet: Identifiable {
        let kind: Kind
        /// 0...1, where 0.3, 0.5, 0.7 and 0.9 are the lower bounds of C, B, A and S.
        let score: Double
        /// KDA, damage or CS or vision per minute, deaths, or the share of your team's kills (0...1).
        let value: Double
        /// The same number over your other recent games of this kind; nil with fewer than three. KDA is total kills and
        /// assists over total deaths (the Summary tile's way), the rest are plain means.
        let yourAverage: Double?
        /// The champion's average at your tier from OP.GG; only KDA has one.
        let rankAverage: Double?

        var id: Kind { kind }
        var name: String { kind.name }
        var letter: Letter { Letter(score: score) }

        /// "3.1 KDA", "7.4 CS/min", "68% kill participation".
        var valueText: String { Self.text(value, kind) }

        static func text(_ value: Double, _ kind: Kind) -> String {
            switch kind {
            case .combat: String(format: "%.1f KDA", value)
            case .damage: "\(Format.grouped(Int(value.rounded()))) damage/min"
            case .farming: String(format: "%.1f CS/min", value)
            case .vision: String(format: "%.1f vision/min", value)
            case .survival: String(format: "%.0f deaths", value)
            case .teamplay: "\(Format.percent(value)) kill participation"
            }
        }
    }

    let facets: [Facet]
    let overall: Letter
    let title: String
    /// Why: "Best at farming: 7.4 CS/min".
    let titleDetail: String

    // MARK: - Roles and scales

    enum Role: Hashable {
        case top, jungle, mid, bottom, support, aram
    }

    /// A value's score by straight lines through the thresholds for C, B, A and S. A scale whose S is below its
    /// C is for numbers where less is better (deaths).
    private struct Scale {
        let c, b, a, s: Double

        var lowerIsBetter: Bool { s < c }

        func score(_ value: Double) -> Double {
            let points: [(x: Double, y: Double)] = lowerIsBetter
                ? [(-c * 1.8, 0), (-c, 0.3), (-b, 0.5), (-a, 0.7), (-s, 0.9), (0, 1)]
                : [(0, 0), (c, 0.3), (b, 0.5), (a, 0.7), (s, 0.9), (s * 1.25, 1)]
            let x = lowerIsBetter ? -value : value
            guard x > points[0].x else { return points[0].y }
            for (low, high) in zip(points, points.dropFirst()) where x <= high.x {
                return low.y + (high.y - low.y) * (x - low.x) / (high.x - low.x)
            }
            return 1
        }

        func scaled(_ factor: Double) -> Scale { Scale(c: c * factor, b: b * factor, a: a * factor, s: s * factor) }
    }

    private static func kdaScale(_ role: Role) -> Scale {
        let base = Scale(c: 1.6, b: 2.4, a: 3.6, s: 5.2)
        return role == .support ? base.scaled(1.25) : base
    }

    private static func damageScale(_ role: Role) -> Scale {
        switch role {
        case .top: Scale(c: 450, b: 600, a: 800, s: 1000)
        case .jungle: Scale(c: 380, b: 520, a: 680, s: 850)
        case .mid: Scale(c: 520, b: 700, a: 900, s: 1100)
        case .bottom: Scale(c: 560, b: 740, a: 950, s: 1200)
        case .support: Scale(c: 200, b: 280, a: 400, s: 520)
        case .aram: Scale(c: 800, b: 1050, a: 1400, s: 1750)
        }
    }

    /// Nil for supports and ARAM, where CS isn't the measure.
    private static func farmingScale(_ role: Role) -> Scale? {
        switch role {
        case .top: Scale(c: 4.8, b: 5.8, a: 7.0, s: 8.0)
        case .jungle: Scale(c: 4.0, b: 4.9, a: 6.0, s: 6.8)
        case .mid: Scale(c: 5.0, b: 6.0, a: 7.3, s: 8.3)
        case .bottom: Scale(c: 5.4, b: 6.5, a: 7.8, s: 8.8)
        case .support, .aram: nil
        }
    }

    /// Nil in ARAM, which has no wards.
    private static func visionScale(_ role: Role) -> Scale? {
        switch role {
        case .support: Scale(c: 1.7, b: 2.3, a: 3.0, s: 3.6)
        case .jungle: Scale(c: 0.7, b: 1.0, a: 1.4, s: 1.8)
        case .top, .mid, .bottom: Scale(c: 0.55, b: 0.8, a: 1.1, s: 1.5)
        case .aram: nil
        }
    }

    /// Deaths per minute.
    private static func survivalScale(_ role: Role) -> Scale {
        role == .aram ? Scale(c: 0.5, b: 0.38, a: 0.25, s: 0.15) : Scale(c: 0.30, b: 0.22, a: 0.14, s: 0.07)
    }

    private static func teamplayScale(_ role: Role) -> Scale {
        role == .aram ? Scale(c: 0.5, b: 0.62, a: 0.75, s: 0.85) : Scale(c: 0.35, b: 0.5, a: 0.65, s: 0.78)
    }

    // MARK: - Reading a game

    /// Queues that are graded: Summoner's Rift (normal, ranked, Clash, Swiftplay, Quickplay) and ARAM.
    private static let riftQueues: Set<Int> = [400, 420, 430, 440, 480, 490, 700]
    private static let aramQueues: Set<Int> = [450, 720]

    @MainActor
    static func isGradable(_ game: HistoryGame) -> Bool {
        guard !game.isRemake, game.durationSeconds >= 600, let queue = game.queueId else { return false }
        return riftQueues.contains(queue) || aramQueues.contains(queue)
    }

    private static func playedAram(_ game: HistoryGame) -> Bool { aramQueues.contains(game.queueId ?? 0) || game.mapId == 12 }

    /// The role a game was played in: the client's guess, else the champion's most-played role on OP.GG, else its class.
    @MainActor
    static func role(of game: HistoryGame) -> Role {
        if playedAram(game) { return .aram }
        let position = MetaPosition(clientPosition: game.me.position) ?? MetaStore.shared.primaryPositions[game.me.championId]
        switch position {
        case .top?: return .top
        case .jungle?: return .jungle
        case .mid?: return .mid
        case .adc?: return .bottom
        case .support?: return .support
        case nil:
            let tags = DataDragon.shared.champion(game.me.championId)?.tags ?? []
            if tags.first == "Support" { return .support }
            if tags.first == "Marksman" { return .bottom }
            if tags.first == "Fighter" || tags.first == "Tank" { return .top }
            return .mid
        }
    }

    /// Whether some game's role has to come from OP.GG's lane meta: the client gave no position and it isn't ARAM.
    @MainActor
    static func needsLaneMeta(_ games: [HistoryGame]) -> Bool {
        games.contains {
            isGradable($0) && !playedAram($0) && MetaPosition(clientPosition: $0.me.position) == nil
        }
    }

    /// Loads the lane meta (one cached OP.GG call) when some game needs it, so a grade is not first drawn on the
    /// class-based role and then changes.
    @MainActor
    static func ensureRoles(for games: [HistoryGame]) async {
        if needsLaneMeta(games) { await MetaStore.shared.ensureLaneMeta() }
    }

    /// Total kills and assists over total deaths for these games, like the history Summary: a deathless game counts for
    /// what it added, not as a KDA of its own.
    private static func pooledKDA(_ games: [HistoryGame]) -> Double {
        let takedowns = games.reduce(0) { $0 + $1.me.kills + $1.me.assists }
        return Double(takedowns) / Double(max(games.reduce(0) { $0 + $1.me.deaths }, 1))
    }

    /// One facet of one game: its raw value and score.
    struct Reading {
        let kind: Kind
        let value: Double
        let score: Double
    }

    /// The facets a game has, or nil when it isn't graded. `detail` adds kill participation; `hasVision` is false for
    /// games whose source has no vision score (OP.GG's lists).
    @MainActor
    static func readings(for game: HistoryGame, detail: GameDetail?, hasVision: Bool = true) -> [Reading]? {
        guard isGradable(game) else { return nil }
        let role = role(of: game)
        let me = game.me
        let minutes = Double(game.durationSeconds) / 60
        var result = [
            Reading(kind: .combat, value: me.kda, score: kdaScale(role).score(me.kda)),
            Reading(kind: .damage, value: Double(me.damage) / minutes, score: damageScale(role).score(Double(me.damage) / minutes)),
        ]
        if let scale = farmingScale(role) {
            result.append(Reading(kind: .farming, value: game.csPerMinute, score: scale.score(game.csPerMinute)))
        }
        if hasVision, let scale = visionScale(role) {
            let perMinute = Double(me.vision) / minutes
            result.append(Reading(kind: .vision, value: perMinute, score: scale.score(perMinute)))
        }
        result.append(Reading(kind: .survival, value: Double(me.deaths),
                              score: survivalScale(role).score(Double(me.deaths) / minutes)))
        if let detail {
            let teamKills = detail.players.filter { $0.teamId == me.teamId }.reduce(0) { $0 + $1.kills }
            if teamKills > 0 {
                let share = min(Double(me.kills + me.assists) / Double(teamKills), 1)
                result.append(Reading(kind: .teamplay, value: share, score: teamplayScale(role).score(share)))
            }
        }
        return result
    }

    /// Games that count toward the same averages: ARAM with ARAM, Rift with Rift.
    @MainActor
    private static func isAram(_ game: HistoryGame) -> Bool { role(of: game) == .aram }

    /// `recent` is your other games (this one is left out), for "vs your average". `rankMeta` is the champion's data at
    /// your tier, only for the KDA comparison with other players; it doesn't change any letter.
    @MainActor
    init?(game: HistoryGame, detail: GameDetail?, recent: [HistoryGame], rankMeta: ChampionMeta?, hasVision: Bool = true) {
        guard let readings = Self.readings(for: game, detail: detail, hasVision: hasVision) else { return nil }
        let role = Self.role(of: game)
        let aram = role == .aram
        let peers = recent.filter { $0.gameId != game.gameId && Self.isGradable($0) && Self.isAram($0) == aram }
        let peerReadings = peers.compactMap { Self.readings(for: $0, detail: nil, hasVision: hasVision) }

        let facets = readings.map { reading -> Facet in
            let values = peerReadings.compactMap { all in all.first { $0.kind == reading.kind }?.value }
            let average = reading.kind == .combat ? Self.pooledKDA(peers) : values.reduce(0, +) / Double(max(values.count, 1))
            return Facet(kind: reading.kind, score: reading.score, value: reading.value,
                         yourAverage: values.count >= 3 ? average : nil,
                         rankAverage: reading.kind == .combat ? rankMeta?.averageKDA : nil)
        }
        let weights = facets.map { $0.kind.weight(for: role) }
        let total = weights.reduce(0, +)
        let overall = total > 0 ? zip(facets, weights).reduce(0) { $0 + $1.0.score * $1.1 } / total : 0
        self.facets = facets
        self.overall = Letter(score: overall)
        (title, titleDetail) = Self.title(game: game, facets: facets, overall: overall)
    }

    /// Tie-break order when two facets score the same.
    private static let priority: [Kind] = [.combat, .farming, .damage, .teamplay, .survival, .vision]

    private static func title(game: HistoryGame, facets: [Facet], overall: Double) -> (String, String) {
        let me = game.me
        if me.deaths == 0 && me.kills + me.assists >= 5 {
            return ("Untouchable", "No deaths, \(me.kills + me.assists) kills and assists")
        }
        let ranked = facets.sorted {
            $0.score != $1.score ? $0.score > $1.score : (priority.firstIndex(of: $0.kind) ?? 0) < (priority.firstIndex(of: $1.kind) ?? 0)
        }
        let strong = facets.filter { $0.score >= 0.7 }.count
        if strong >= 3, let weakest = ranked.last, weakest.score >= 0.5 {
            return ("All-Rounder", "\(strong) of \(facets.count) facets at A or better")
        }
        if let best = ranked.first, best.score >= 0.7 {
            return (best.kind.title, "Best at \(best.name.lowercased()): \(best.valueText)")
        }
        if let best = ranked.first, best.score >= 0.5 {
            return ("Steady Hand", "Best at \(best.name.lowercased()): \(best.valueText)")
        }
        return ("Off Day", overall < 0.3 ? "Most numbers were under the usual for the role" : "Nothing stood out either way")
    }

    // MARK: - Averages over many games

    /// The average score and value of each facet over games (their own facet only, so a support's missing farming
    /// doesn't pull anything down; KDA is total kills and assists over total deaths). `details` supplies kill
    /// participation for the games that have one. A facet seen in fewer than `minimum` games is left out.
    struct Average {
        let kind: Kind
        let score: Double
        let value: Double
        let games: Int

        var letter: Letter { Letter(score: score) }
    }

    @MainActor
    static func averages(of games: [HistoryGame], details: [Int: GameDetail], hasVision: Bool = true, minimum: Int = 5) -> [Average] {
        var scores: [Kind: [Double]] = [:]
        var values: [Kind: [Double]] = [:]
        var graded: [HistoryGame] = []
        for game in games {
            guard let readings = Self.readings(for: game, detail: details[game.gameId], hasVision: hasVision) else { continue }
            graded.append(game)
            for reading in readings {
                scores[reading.kind, default: []].append(reading.score)
                values[reading.kind, default: []].append(reading.value)
            }
        }
        return Kind.allCases.compactMap { kind in
            guard let found = scores[kind], found.count >= minimum else { return nil }
            // Every graded game has a combat reading, so `graded` is exactly the games behind that average.
            let value = kind == .combat ? Self.pooledKDA(graded) : (values[kind] ?? []).reduce(0, +) / Double(found.count)
            return Average(kind: kind, score: found.reduce(0, +) / Double(found.count), value: value, games: found.count)
        }
    }
}
