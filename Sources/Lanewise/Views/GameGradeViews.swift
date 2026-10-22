import SwiftUI

extension GameGrade.Letter {
    /// S and A read as good, B plain, C as a caution, D as bad; the letter itself always carries the meaning.
    var color: Color {
        switch self {
        case .s, .a: Palette.positive
        case .b: Palette.label
        case .c: Palette.caution
        case .d: Palette.negative
        }
    }
}

/// A letter in a tinted square.
struct GradeBadge: View {
    let letter: GameGrade.Letter
    var size: CGFloat = 32

    var body: some View {
        Text(letter.label)
            .font(.numeral(size * 0.55, .bold))
            .foregroundStyle(letter.color)
            .frame(width: size, height: size)
            .background(letter.color.opacity(0.15), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityLabel("Grade \(letter.label)")
    }
}

/// The game's grade as one row at the bottom of the post-game card: the overall letter, a title, and a letter per facet.
/// Hidden when grading is off (Settings > General > After a game) or the game isn't graded (a remake, a short game,
/// a queue other than Summoner's Rift and ARAM).
struct GameGradeStrip: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MatchHistoryStore.self) private var store
    let game: HistoryGame

    var body: some View {
        if settings.showGameGrade,
           let grade = GameGrade(game: game, detail: store.details[game.gameId]?.value, recent: store.games, rankMeta: nil,
                                 hasVision: store.hasVisionScore) {
            VStack(spacing: 0) {
                RowDivider(inset: 0)
                InsetRow(minHeight: 52) {
                    GradeBadge(letter: grade.overall, size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(grade.title).font(.system(size: 13, weight: .semibold))
                        Text(grade.titleDetail)
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.secondaryLabel)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 12) {
                        ForEach(grade.facets) { facet in
                            VStack(spacing: 3) {
                                GradeBadge(letter: facet.letter, size: 22)
                                Text(facet.name).font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel)
                            }
                            .help("\(facet.name): \(facet.valueText)")
                        }
                    }
                }
                .help("Graded on your numbers for the role, not on the result")
            }
            .task(id: game.gameId) {
                async let roles: Void = GameGrade.ensureRoles(for: [game])  // no position from the client: the champion's usual role
                await store.loadDetail(game.gameId)  // for kill participation
                await roles
            }
        }
    }
}

/// The inspector's version: every facet with its number, how it compares with your other games, and the rank average
/// where OP.GG has one.
struct GameGradeSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MatchHistoryStore.self) private var store
    @Environment(MetaStore.self) private var meta
    let game: HistoryGame

    var body: some View {
        if settings.showGameGrade, let grade = GameGrade(game: game, detail: store.details[game.gameId]?.value, recent: store.games,
                                                        rankMeta: rankMeta, hasVision: store.hasVisionScore) {
            InsetSection("Grade", trailing: store.isOwn ? "Your play, not the result" : "The play, not the result", footer: footer) {
                InsetRow(minHeight: 52) {
                    GradeBadge(letter: grade.overall, size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(grade.title).font(.system(size: 14, weight: .semibold))
                        Text(grade.titleDetail)
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(grade.facets) { facet in
                    RowDivider()
                    FacetRow(facet: facet, rankLabel: rankLabel, isOwn: store.isOwn, pool: GameGrade.role(of: game) == .aram ? "ARAM" : "Rift")
                }
            }
            .task(id: game.gameId) {
                async let roles: Void = GameGrade.ensureRoles(for: [game])
                await store.loadDetail(game.gameId)  // kill participation
                if let mode = rankMode { await meta.ensureChampion(game.me.championId, MetaPosition(clientPosition: game.me.position), mode) }
                await roles
            }
        }
    }

    /// Only your own games are compared with the rank average: it is the champion's average at your tier.
    private var rankMode: GameMode? {
        let mode = GameMode(mapId: game.mapId, queueId: game.queueId)
        return store.isOwn && mode.metaMode != nil ? mode : nil
    }

    private var rankMeta: ChampionMeta? {
        guard let mode = rankMode else { return nil }
        return meta.champion(game.me.championId, MetaPosition(clientPosition: game.me.position), mode)?.value
    }

    /// "Gold" or "Emerald+": the tier of the data actually used.
    private var rankLabel: String? {
        rankMeta.map { BuildTier.label($0.rankFilter) }
    }

    private var footer: String {
        "Letters compare each number with what's typical for the role. "
            + (rankMode != nil ? "OP.GG has a rank average for KDA only, so the other facets have none."
                               : "Rank averages are only shown for your own games.")
    }
}

private struct FacetRow: View {
    let facet: GameGrade.Facet
    let rankLabel: String?
    /// Your own game: the comparison is with your other games, otherwise with the player's.
    let isOwn: Bool
    /// The games the average is over: "Rift" with Rift, "ARAM" with ARAM (the post-game card's averages take every queue).
    let pool: String

    var body: some View {
        InsetRow(minHeight: 44) {
            VStack(alignment: .leading, spacing: 1) {
                Text(facet.name).font(.system(size: 13, weight: .medium))
                Text(facet.valueText).font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
                if let comparison {
                    Text(comparison).font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
                }
            }
            Spacer(minLength: 4)
            if let average = facet.yourAverage { delta(average) }
            GradeBadge(letter: facet.letter, size: 24)
        }
    }

    /// "Your Rift average 2.4 · Gold average 2.9" ("Their Rift average" for a looked-up player); the rank average only where there is one.
    private var comparison: String? {
        var parts: [String] = []
        if let average = facet.yourAverage { parts.append("\(isOwn ? "Your" : "Their") \(pool) average \(Self.number(average, facet.kind))") }
        if let rankLabel, let rank = facet.rankAverage { parts.append("\(rankLabel) average \(Self.number(rank, facet.kind))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// ▲ or ▼ with the difference from your average; for deaths, fewer is better.
    private func delta(_ average: Double) -> some View {
        let diff = facet.value - average
        let better = facet.kind == .survival ? diff <= 0 : diff >= 0
        return glyphText(Self.number(abs(diff), facet.kind), glyph: diff >= 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill", size: 11, weight: .medium)
            .foregroundStyle(better ? Palette.positive : Palette.negative)
            .help("\(diff >= 0 ? "Above" : "Below") \(isOwn ? "your" : "their") \(pool) average")
    }

    private static func number(_ value: Double, _ kind: GameGrade.Kind) -> String {
        switch kind {
        case .damage: Format.grouped(Int(value.rounded()))
        case .teamplay: Format.percent(value)
        default: String(format: "%.1f", value)
        }
    }
}
