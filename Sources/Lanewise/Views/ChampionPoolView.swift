import SwiftUI

/// Your champions by role from your last Summoner's Rift games and your mastery, which of them are strong this
/// patch, and which drag your win rate down. Opening it loads up to 60 games and OP.GG's lane meta (both cached);
/// nothing is requested before that.
struct ChampionPoolView: View {
    @Environment(GameMonitor.self) private var monitor
    @Environment(MatchHistoryStore.self) private var history
    @Environment(MetaStore.self) private var meta
    @State private var picked: MetaPosition?
    private let account = AccountStore.shared

    /// Three pages of match history.
    static let gamesToLoad = 60

    /// The games the pool is built from: the sample ones in a preview, which has more than the sample history.
    static func games(_ monitor: GameMonitor, _ history: MatchHistoryStore) -> [HistoryGame] {
        monitor.status == .demo ? DemoData.poolGames() : history.games
    }

    var body: some View {
        let games = Self.games(monitor, history)
        if monitor.status == .searching && games.isEmpty {
            LeagueNotRunningView()
        } else {
            let report = ChampionPoolReport(
                games: games, mastery: account.mastery,
                laneMeta: { meta.laneMetaEntry($0, $1) }, primaryRole: { meta.primaryPositions[$0] }
            )
            DetailPage {
                SummarySection(report: report, loading: history.isLoading, error: history.error)
                if report.games > 0 {
                    BestByRole(report: report, picked: $picked)
                    StrongSection(picks: report.strongThisPatch)
                    DragDownSection(drags: report.dragDown, average: report.winrate)
                    Text("Roles come from the client's lane guess for each game, or the champion's usual role when it can't tell. Summoner's Rift only: ARAM, Arena, bot games and remakes are left out.")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondaryLabel)
                        .padding(.top, -10)
                }
            }
            .task(id: monitor.me?.puuid ?? monitor.status.debugName) {
                if monitor.status != .demo { await ProgressHistory.load(history, atLeast: Self.gamesToLoad) }
                if !Self.games(monitor, history).isEmpty { await meta.ensureLaneMeta() }
            }
        }
    }
}

// MARK: - Summary

private struct SummarySection: View {
    let report: ChampionPoolReport
    let loading: Bool
    let error: String?

    var body: some View {
        InsetSection("Summary", trailing: report.games > 0 ? "\(report.games) games, remakes excluded" : nil) {
            if report.games > 0 {
                InfoStrip(cells: [
                    .init(value: AnyView(RatedPercent(value: report.winrate, games: report.games, size: 17)), label: "Win rate"),
                    .init(value: AnyView(Text("\(report.wins)–\(report.games - report.wins)").font(.numeral(17))), label: "Record"),
                    .init(value: AnyView(Text("\(report.champions)").font(.numeral(17))), label: "Champions"),
                    .init(value: AnyView(Text(report.roles.first?.role.label ?? "—").font(.system(size: 17, weight: .semibold))), label: "Main role"),
                ])
            } else if loading {
                LoadingRow(text: "Loading match history…")
            } else if let error {
                InsetRow {
                    Text("Couldn't load your match history: \(error)").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
                }
            } else {
                InsetRow {
                    Text("No Summoner's Rift games yet. Ranked, normal, Swiftplay and Quickplay games appear here.")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.secondaryLabel)
                }
            }
        }
    }
}

// MARK: - Best by role

private struct BestByRole: View {
    let report: ChampionPoolReport
    @Binding var picked: MetaPosition?

    var body: some View {
        let roles = MetaPosition.allCases.filter { report.byRole[$0]?.isEmpty == false }
        let role = picked.flatMap { roles.contains($0) ? $0 : nil } ?? report.roles.first?.role ?? roles.first
        let picks = role.flatMap { report.byRole[$0] } ?? []
        InsetSection("Best champions", footer: "Ranked by win rate, pulled toward your average while there are few games. Champions with no games here come from your mastery.", accessory: {
            Picker("Role", selection: Binding(get: { role ?? .mid }, set: { picked = $0 })) {
                ForEach(roles, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }) {
            header
            RowDivider(inset: 0)
            ForEach(Array(picks.enumerated()), id: \.element.id) { index, pick in
                if index > 0 { RowDivider(inset: 46) }
                BestRow(pick: pick)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Champion").frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)
            Text("Win rate").frame(width: 64, alignment: .leading)
            Text("KDA").frame(width: 64, alignment: .leading)
            Text("Mastery").frame(width: 84, alignment: .leading)
            Text("This patch").frame(width: 84, alignment: .leading)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(Palette.secondaryLabel)
        .padding(.horizontal, 10)
        .frame(height: 24)
    }
}

private struct BestRow: View {
    let pick: ChampionPoolReport.Pick

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Avatar(champion: pick.champion, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(DataDragon.shared.champion(pick.champion)?.name ?? "Champion").font(.system(size: 13, weight: .medium))
                    Text(pick.games > 0 ? "\(pick.games) \(pick.games == 1 ? "game" : "games")" : "No games lately")
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
                }
            }
            .frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)

            Group {
                if let winrate = pick.winrate {
                    VStack(alignment: .leading, spacing: 1) {
                        RatedPercent(value: winrate, games: pick.games, size: 13)
                        Text("\(pick.wins)–\(pick.games - pick.wins)").font(.system(size: 11)).monospacedDigit()
                            .foregroundStyle(Palette.secondaryLabel)
                    }
                } else {
                    dash
                }
            }
            .frame(width: 64, alignment: .leading)

            Group {
                if let kda = pick.kda, let deaths = pick.deathsPerGame {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Format.decimal(kda)).font(.numeral(13, .medium))
                        Text("\(Format.decimal(deaths)) deaths").font(.system(size: 11)).monospacedDigit()
                            .foregroundStyle(Palette.secondaryLabel)
                    }
                } else {
                    dash
                }
            }
            .frame(width: 64, alignment: .leading)

            MasteryCell(mastery: pick.mastery).frame(width: 84, alignment: .leading)
            PatchCell(meta: pick.meta).frame(width: 84, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .onTapGesture { Navigation.shared.showChampion(pick.champion, position: pick.role) }
        .help("Click for its runes, build and matchups in Champions")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var dash: some View { Text("—").foregroundStyle(Palette.tertiaryLabel) }
}

/// "M8" and the points: how much you've played the champion over all seasons.
private struct MasteryCell: View {
    let mastery: MasteryInfo?

    var body: some View {
        if let mastery {
            VStack(alignment: .leading, spacing: 1) {
                Text("Level \(mastery.level)").font(.system(size: 13).monospacedDigit())
                Text("\(Format.compact(mastery.points)) pts").font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(Palette.secondaryLabel)
            }
        } else {
            Text("—").foregroundStyle(Palette.tertiaryLabel)
        }
    }
}

/// OP.GG's lane meta tier for the champion in this role, with a star for the top two.
private struct PatchCell: View {
    let meta: LaneMetaEntry?

    var body: some View {
        if let tier = meta?.tier {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    if tier <= 2 { Image(systemName: "star.fill").font(.system(size: 9)) }
                    Text("Tier \(tier)").font(.system(size: 13).monospacedDigit())
                }
                Text("\(Format.percent(meta?.winRate)) win").font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(Palette.secondaryLabel)
            }
        } else {
            Text("—").foregroundStyle(Palette.tertiaryLabel)
        }
    }
}

// MARK: - Strong this patch

private struct StrongSection: View {
    let picks: [ChampionPoolReport.Pick]

    var body: some View {
        InsetSection("Strong this patch", footer: "Champions in your pool that OP.GG's lane meta ranks tier 1 or 2 in the role, or climbing fast.") {
            if picks.isEmpty {
                InsetRow {
                    Text("None of your champions stand out this patch.").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
                }
            }
            ForEach(Array(picks.enumerated()), id: \.element.id) { index, pick in
                if index > 0 { RowDivider(inset: 46) }
                InsetRow(minHeight: 48) {
                    Avatar(champion: pick.champion, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(DataDragon.shared.champion(pick.champion)?.name ?? "Champion").font(.system(size: 13, weight: .medium))
                        Text(yours(pick)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        HStack(spacing: 3) {
                            if (pick.meta?.tier ?? 9) <= 2 { Image(systemName: "star.fill").font(.system(size: 9)) }
                            Text(reason(pick)).font(.system(size: 13, weight: .medium))
                        }
                        Text("\(pick.role.label) · \(Format.percent(pick.meta?.winRate)) win rate").font(.system(size: 11)).monospacedDigit()
                            .foregroundStyle(Palette.secondaryLabel)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { Navigation.shared.showChampion(pick.champion, position: pick.role) }
                .help("Click for its runes, build and matchups in Champions")
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
            }
        }
    }

    private func reason(_ pick: ChampionPoolReport.Pick) -> String {
        guard let meta = pick.meta, let tier = meta.tier else { return "" }
        if tier <= 2 { return "Tier \(tier)" }
        return "Up \(ChampionPoolReport.rise(meta) ?? 0) places"
    }

    /// Your own record with the champion, or what you have on it when there are no games.
    private func yours(_ pick: ChampionPoolReport.Pick) -> String {
        if let winrate = pick.winrate {
            return "You: \(pick.wins)–\(pick.games - pick.wins) · \(Format.percent(winrate))"
        }
        return pick.mastery.map { "No games lately · level \($0.level)" } ?? "No games lately"
    }
}

// MARK: - Dragging you down

private struct DragDownSection: View {
    let drags: [ChampionPoolReport.Drag]
    let average: Double?

    var body: some View {
        InsetSection("Dragging you down", footer: "Champions with \(ChampionPoolReport.minDragDownGames) or more games that win under 45% of the time, or well under your average of \(Format.percent(average)).") {
            if drags.isEmpty {
                InsetRow {
                    Text("No champion stands out. Nothing with \(ChampionPoolReport.minDragDownGames) or more games is winning well under your average.")
                        .font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
                }
            }
            ForEach(Array(drags.enumerated()), id: \.element.id) { index, drag in
                if index > 0 { RowDivider(inset: 46) }
                InsetRow(minHeight: 48) {
                    Avatar(champion: drag.champion, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(DataDragon.shared.champion(drag.champion)?.name ?? "Champion").font(.system(size: 13, weight: .medium))
                        Text([drag.role?.label, "\(drag.games) games · \(drag.wins)–\(drag.games - drag.wins)"].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        RatedPercent(value: drag.winrate, games: drag.games, size: 13)
                        if drag.gap > 0 {
                            Text("\(drag.gap) \(drag.gap == 1 ? "point" : "points") under your average").font(.system(size: 11)).monospacedDigit()
                                .foregroundStyle(Palette.secondaryLabel)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
