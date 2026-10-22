import SwiftUI

/// Champ select, before you lock in: champions worth a look for your position (OP.GG's lane meta), minus the banned
/// and the taken ones, in the order you pick. It only shows; nothing here touches the client.
struct PickBoardSection: View {
    @Environment(GameMonitor.self) private var monitor
    @Environment(MetaStore.self) private var store
    @Environment(AppSettings.self) private var settings

    /// The sorted candidates, recomputed when their inputs change (champ select updates every 1.5 s).
    @State private var rows: [PickCandidate] = []
    @State private var laneMetaChecked = false
    @State private var showAll = false

    private static let collapsedCount = 8
    private static let expandedCount = 20

    /// The saved sort, unless a snapshot scene picked one.
    private var sort: PickBoardSort { SnapshotHooks.pickBoardSort ?? settings.pickBoardSort }

    /// What the sorted rows are computed from; the task reruns only when this changes.
    private struct Inputs: Hashable {
        var position: MetaPosition?
        var sort: PickBoardSort
        var laneMeta: Int
        var taken: [Int]
        var allies: [Int]
        var enemy: Int?
        var matchup: Int
        var owned: Int
        var mastery: Int
        var history: Int
    }

    var body: some View {
        let position = monitor.myLane
        let opponent = position.flatMap { LanePrediction.laneOpponent(monitor, store, position: $0) }
        let anchor = opponent.flatMap { PickBoard.anchorOpponent(position: $0.position, enemy: $0.champion, store: store) }
        let matchup = opponent.flatMap { enemy in anchor.flatMap { store.matchup(enemy.champion, $0, enemy.position) } }
        let account = AccountStore.shared
        let inputs = Inputs(
            position: position, sort: sort, laneMeta: position.flatMap { store.laneMeta[$0]?.count } ?? 0,
            taken: PickBoard.unavailable(monitor).sorted(),
            allies: monitor.champSelect.filter { !$0.isLocalPlayer }.compactMap(\.championId).sorted(),
            enemy: opponent?.champion, matchup: matchup?.value?.counters.count ?? 0,
            owned: account.owned?.count ?? -1, mastery: account.mastery?.count ?? -1, history: PickBoard.history(monitor).count
        )

        InsetSection("Pick board", trailing: position?.label) {
            controls(position)
            RowDivider(inset: 0)
            content(position, opponent, matchup)
        }
        .task { await loadLaneMeta() }
        .task(id: inputs) {
            guard let position else {
                rows = []
                return
            }
            rows = PickBoard.sorted(
                PickBoard.candidates(position: position, monitor: monitor, store: store, account: account,
                                     history: PickBoard.history(monitor), matchup: matchup?.value),
                by: sort
            )
        }
        // The Matchup order needs the enemy laner's table: one guide, only when that order is chosen.
        .task(id: "\(sort.rawValue)|\(opponent?.champion ?? 0)|\(anchor ?? 0)|\(position?.rawValue ?? "-")") {
            guard sort == .matchup, let opponent, let anchor else { return }
            await store.ensureMatchup(opponent.champion, anchor, opponent.position)
        }
    }

    private func loadLaneMeta() async {
        await store.ensureLaneMeta()
        laneMetaChecked = true
    }

    // MARK: - Controls

    @ViewBuilder private func controls(_ position: MetaPosition?) -> some View {
        if monitor.myPosition == nil {
            InsetRow {
                // The queue assigns no role (blind pick). The choice is kept in memory, and the lane matchup follows it.
                Text("Role").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
                Picker("Role", selection: Binding(get: { monitor.chosenRole }, set: { monitor.chosenRole = $0 })) {
                    Text("Choose").tag(MetaPosition?.none)
                    ForEach(MetaPosition.allCases, id: \.self) { Text($0.label).tag(MetaPosition?.some($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            RowDivider(inset: 0)
        }
        InsetRow {
            Picker("Order by", selection: Binding(get: { sort }, set: { settings.pickBoardSort = $0; SnapshotHooks.pickBoardSort = nil })) {
                ForEach(PickBoardSort.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    // MARK: - Rows

    @ViewBuilder private func content(_ position: MetaPosition?, _ opponent: LaneOpponent?, _ matchup: MetaLoad<LaneMatchup>?) -> some View {
        let enemyName = opponent.flatMap { DataDragon.shared.champion($0.champion)?.name }
        if position == nil {
            note("Choose a role to see champions for it.", symbol: "hand.point.up.left")
        } else if rows.isEmpty {
            if let position, store.laneMeta[position]?.isEmpty ?? true {
                if laneMetaChecked {
                    note("Champions for this role aren't available right now.", symbol: "exclamationmark.circle")
                } else {
                    LoadingRow(text: "Loading champions…")
                }
            } else {
                note("Every champion for this role is banned or taken.", symbol: "checkmark.circle")
            }
        } else {
            header(enemyName)
            let shown = Array(rows.prefix(showAll ? Self.expandedCount : Self.collapsedCount))
            ForEach(shown) { candidate in
                RowDivider(inset: 46)
                PickRow(candidate: candidate, sort: sort)
            }
            if rows.count > Self.collapsedCount {
                RowDivider(inset: 0)
                InsetRow(minHeight: 30) {
                    Button(showAll ? "Show fewer" : "Show more") { showAll.toggle() }
                        .buttonStyle(.borderless)
                        .font(.system(size: 12))
                    Spacer()
                }
            }
            RowDivider(inset: 0)
            InsetRow(minHeight: 28) {
                Text(footnote(opponent, matchup))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func note(_ text: String, symbol: String) -> some View {
        InsetRow {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
            Text(text).font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
        }
    }

    /// Column titles over the numbers on each row.
    private func header(_ enemyName: String?) -> some View {
        InsetRow(minHeight: 22) {
            Text("Champion").frame(maxWidth: .infinity, alignment: .leading)
            switch sort {
            case .matchup: Text(enemyName.map { "vs \($0)" } ?? "Matchup").lineLimit(1).frame(width: 78, alignment: .trailing)
            case .mine: Text("Yours").frame(width: 78, alignment: .trailing)
            case .teamFit: Text("Fit").frame(width: PickRow.rateWidth, alignment: .trailing)
            case .meta: EmptyView()
            }
            Text("Tier").frame(width: PickRow.tierWidth, alignment: .trailing)
            Text("Win").frame(width: PickRow.rateWidth, alignment: .trailing)
            Text("Pick").frame(width: PickRow.rateWidth, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(Palette.secondaryLabel)
    }

    private func footnote(_ opponent: LaneOpponent?, _ matchup: MetaLoad<LaneMatchup>?) -> String {
        let taken = "Banned champions and picks already taken are left out."
        let owned = AccountStore.shared.owned == nil ? "" : " Dimmed champions aren't unlocked on this account."
        switch sort {
        case .meta:
            return "OP.GG's lane tiers for your role, best first. \(taken)\(owned)"
        case .matchup:
            guard let opponent, let enemy = DataDragon.shared.champion(opponent.champion)?.name else {
                return "Matchup order needs the enemy \(opponent?.position.label ?? "lane") pick; showing the lane tiers until then."
            }
            switch matchup {
            case .failed?: return "No matchup table for \(enemy) right now; showing the lane tiers."
            case .loaded?: return "Win rate against \(enemy)\(opponent.certainty == .predicted ? " (predicted)" : ""), from OP.GG's matchup table for \(opponent.position.label), not split by rank. Needs \(PickBoard.minMatchupGames)+ games. \(taken)\(owned)"
            default: return "Loading how each champion does against \(enemy)…"
            }
        case .teamFit:
            return monitor.champSelect.contains { !$0.isLocalPlayer && $0.championId != nil }
                ? "Fit scores damage balance, a frontline and crowd control alongside your teammates' picks. \(taken)\(owned)"
                : "Your teammates haven't picked yet, so there is nothing to fit around."
        case .mine:
            return "Your games on each champion (Summoner's Rift) and your mastery. \(taken)\(owned)"
        }
    }
}

private struct PickRow: View {
    static let tierWidth: CGFloat = 30
    static let rateWidth: CGFloat = 46

    let candidate: PickCandidate
    let sort: PickBoardSort

    var body: some View {
        let info = DataDragon.shared.champion(candidate.champion)
        InsetRow(minHeight: 46) {
            Group {
                Avatar(champion: candidate.champion, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(info?.name ?? "").font(.system(size: 13)).lineLimit(1)
                    if let detail = detail(info) {
                        Text(detail).font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel).lineLimit(1)
                    }
                }
            }
            .opacity(candidate.pickable ? 1 : 0.6)
            if !candidate.pickable {
                Text("Not owned").font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
            }
            Spacer(minLength: 4)
            Group {
                key
                tier
                RatedPercent(value: candidate.meta?.winRate, games: candidate.meta?.play ?? 0, size: 13, weight: .regular)
                    .frame(width: Self.rateWidth, alignment: .trailing)
                Text(Format.percent(candidate.meta?.pickRate)).font(.numeral(13, .regular))
                    .frame(width: Self.rateWidth, alignment: .trailing)
            }
            .opacity(candidate.pickable ? 1 : 0.6)
        }
        .accessibilityElement(children: .combine)
    }

    private var tier: some View {
        HStack(spacing: 2) {
            if let tier = candidate.meta?.tier, tier <= 2 { Image(systemName: "star.fill").font(.system(size: 8)) }
            Text(candidate.meta?.tier.map(String.init) ?? "—").font(.numeral(13, .regular))
        }
        .frame(width: Self.tierWidth, alignment: .trailing)
    }

    /// The column the chosen order is about, when it has numbers of its own.
    @ViewBuilder private var key: some View {
        switch sort {
        case .matchup:
            VStack(alignment: .trailing, spacing: 1) {
                if let rate = candidate.matchupWinRate {
                    RatedPercent(value: rate, games: candidate.matchupGames ?? 0)
                    Text("\(Format.grouped(candidate.matchupGames ?? 0)) games").font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel)
                } else {
                    Text("—").font(.numeral(13, .regular)).foregroundStyle(Palette.secondaryLabel)
                }
            }
            .frame(width: 78, alignment: .trailing)
        case .mine:
            VStack(alignment: .trailing, spacing: 1) {
                if candidate.mine.games > 0 {
                    RatedPercent(value: candidate.mine.winRate, games: candidate.mine.games)
                    Text("\(candidate.mine.games) game\(candidate.mine.games == 1 ? "" : "s")").font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel)
                } else {
                    Text("—").font(.numeral(13, .regular)).foregroundStyle(Palette.secondaryLabel)
                }
            }
            .frame(width: 78, alignment: .trailing)
        case .teamFit:
            // The score behind the order: gaps it fills count for it, doubling up against.
            let score = candidate.fit.score
            Text(score == 0 ? "—" : (score > 0 ? "+" : "−") + abs(score).formatted(.number.precision(.fractionLength(0...1))))
                .font(.numeral(13, .regular))
                .foregroundStyle(score > 0 ? Palette.positive : score < 0 ? Palette.negative : Palette.secondaryLabel)
                .frame(width: Self.rateWidth, alignment: .trailing)
        case .meta:
            EmptyView()
        }
    }

    /// Why it's here: what the chosen order measures, then how it fits the team.
    private func detail(_ info: ChampionInfo?) -> String? {
        var parts: [String] = []
        switch sort {
        case .mine:
            if let mastery = candidate.mine.mastery { parts.append("Mastery \(mastery.level) · \(Format.compact(mastery.points)) points") }
        case .matchup, .meta, .teamFit:
            break
        }
        parts += candidate.fit.reasons.prefix(2)
        if parts.isEmpty, let tags = info?.tags, !tags.isEmpty { parts.append(tags.joined(separator: ", ")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
