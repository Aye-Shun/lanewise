import SwiftUI

/// Win rate and stats with each friend you queue with, from the ten-player details of your last games.
struct DuoStatsSection: View {
    @Environment(GameMonitor.self) private var monitor
    @Environment(MatchHistoryStore.self) private var history
    private let duo = DuoStatsStore.shared

    var body: some View {
        let report = DuoReport(games: history.games, details: history.details, friends: AccountStore.shared.friends)
        InsetSection("Duo partners", trailing: report.games > 0 ? "Last \(report.games) games" : nil,
                     footer: "A partner is a friend you played with, or anyone on your team in \(DuoReport.minGamesTogether) or more of your last \(DuoReport.maxGames) games. Names come from your own match history.") {
            if report.partners.isEmpty {
                emptyRow(report)
            } else {
                header
                RowDivider(inset: 0)
                ForEach(Array(report.partners.enumerated()), id: \.element.id) { index, partner in
                    if index > 0 { RowDivider(inset: 46) }
                    PartnerRow(partner: partner, overall: report.winrate)
                }
            }
            if case .reading(let done, let total) = duo.phase, total > 0 {
                RowDivider(inset: 0)
                InsetRow {
                    ProgressView(value: Double(done), total: Double(total)).frame(width: 120)
                    Text("Reading game \(done + 1) of \(total)…")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondaryLabel)
                }
            }
        }
        .task(id: monitor.me?.puuid ?? monitor.status.debugName) {
            await duo.load(history: history)
        }
    }

    @ViewBuilder private func emptyRow(_ report: DuoReport) -> some View {
        if history.games.isEmpty && monitor.status == .searching {
            InsetRow {
                Text("Open League to see who you play with.").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
            }
        } else if report.games == 0 && duo.phase != .done {
            LoadingRow(text: "Reading your recent games…")
        } else {
            InsetRow {
                Text(report.games == 0 ? "No games to look at yet." : "No regular partners yet.")
                    .font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Partner").frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
            Text("Together").frame(width: 76, alignment: .leading)
            Text("Win rate").frame(width: 76, alignment: .leading)
            Text("Vs. overall").frame(width: 96, alignment: .leading)
            Text("Your KDA").frame(width: 60, alignment: .leading)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(Palette.secondaryLabel)
        .padding(.horizontal, 10)
        .frame(height: 24)
    }
}

private struct PartnerRow: View {
    let partner: DuoReport.Partner
    let overall: Double?

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Avatar(champion: partner.champions.first, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(partner.name ?? "Player").font(.system(size: 13, weight: .medium)).lineLimit(1)
                        if partner.isFriend {
                            Image(systemName: "person.2.fill").font(.system(size: 9)).foregroundStyle(Color.accentColor)
                                .help("On your friends list")
                        }
                    }
                    Text(champions).font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel).lineLimit(1)
                }
            }
            .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text("\(partner.games) games").font(.system(size: 13).monospacedDigit())
                Text("\(partner.wins)–\(partner.games - partner.wins)").font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(Palette.secondaryLabel)
            }
            .frame(width: 76, alignment: .leading)

            RatedPercent(value: partner.winrate, games: partner.games, size: 13)
                .frame(width: 76, alignment: .leading)

            against.frame(width: 96, alignment: .leading)

            Text(Format.decimal(partner.kda)).font(.numeral(13, .medium))
                .frame(width: 60, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    /// Their champions with you, up to three.
    private var champions: String {
        partner.champions.prefix(3).compactMap { DataDragon.shared.champion($0)?.name }.joined(separator: ", ")
    }

    /// Points above or below your win rate across the same games, plain when it's within the noise.
    @ViewBuilder private var against: some View {
        if let overall {
            let diff = Int(((partner.winrate - overall) * 100).rounded())
            VStack(alignment: .leading, spacing: 1) {
                if abs(diff) < 3 || partner.games < 3 {
                    Text("About the same").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
                } else {
                    glyphText("\(abs(diff)) points", glyph: diff > 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill", size: 13)
                        .foregroundStyle(diff > 0 ? Palette.positive : Palette.negative)
                }
                Text("overall \(Format.percent(overall))").font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(Palette.secondaryLabel)
            }
        } else {
            Text("—").foregroundStyle(Palette.tertiaryLabel)
        }
    }
}
