import SwiftUI

/// The lane matchup card (Draft and Game Plan): how your champion fares against your lane opponent, from
/// OP.GG's lane matchup guide. The opponent is known (the game or the client says so) or predicted from the
/// enemy picks. The guide's tip and play style are advice, so they show only before the game's live data starts.
struct MatchupCardSection: View {
    enum Context {
        case draft, gamePlan
    }

    let context: Context

    @Environment(GameMonitor.self) private var monitor
    @Environment(MetaStore.self) private var store
    @Environment(AppSettings.self) private var settings
    /// Game Plan only: nil follows the default (open at the loading screen, closed once the game is live).
    @State private var expanded: Bool?

    var body: some View {
        let mine = monitor.myChampionId
        let opponent = LanePrediction.laneOpponent(monitor, store)

        if settings.showMatchupCard, monitor.gameMode.isRift, let mine, let position = monitor.myLane {
            Group {
                if let opponent {
                    card(mine, opponent)
                } else if context == .draft {
                    InsetSection("Lane matchup") {
                        InsetRow {
                            Image(systemName: "hourglass").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
                            Text("The enemy \(position.label.lowercased()) laner shows up once they pick.")
                                .font(.system(size: 13))
                                .foregroundStyle(Palette.secondaryLabel)
                        }
                    }
                }
            }
            .task(id: "\(mine)|\(opponent?.champion ?? 0)|\(opponent?.position.rawValue ?? "-")|\(monitor.localLockedIn)") {
                // Lane meta's role rates are what the prediction runs on.
                await store.ensureLaneMeta()
                // The guide is about 47 KB: not for every champion hovered past.
                guard await monitor.settledOnPick() else { return }
                await store.ensureMatchup(mine, opponent?.champion, opponent?.position)
                // The opponent's own page, for what they usually build in this lane.
                await store.ensureChampion(opponent?.champion, opponent?.position, monitor.gameMode, sample: .other)
            }
        }
    }

    @ViewBuilder private func card(_ mine: Int, _ opponent: LaneOpponent) -> some View {
        let load = store.matchup(mine, opponent.champion, opponent.position)
        let live = monitor.live != nil
        let isOpen = context == .draft || (expanded ?? !live)

        // What the opponent's champion usually takes in this lane (everyone else's champion is the default sample).
        let theirs = store.champion(opponent.champion, opponent.position, monitor.gameMode, sample: .other)?.value
        let footer = "OP.GG's guide for this exact matchup, not split by rank."
            + (theirs == nil ? "" : " Their build is the opponent's most common one in this lane, whoever they face.")

        InsetSection("Lane matchup", footer: isOpen ? footer : nil) {
            let header = MatchupHeader(mine: mine, opponent: opponent, matchup: load?.value,
                                       collapsible: context == .gamePlan, isOpen: isOpen)
            if context == .gamePlan {
                Button { expanded = !isOpen } label: { header }
                    .buttonStyle(.plain)
                    .accessibilityHint(isOpen ? "Hides the matchup details" : "Shows the matchup details")
            } else {
                header
            }

            if isOpen {
                RowDivider(inset: 0)
                switch load {
                case .loaded(let matchup)?:
                    MatchupBody(matchup: matchup, live: live, opponentBuild: theirs)
                case .failed(let message)?:
                    InsetRow { Text(message).sfont(13).foregroundStyle(Palette.secondaryLabel) }
                default:
                    LoadingRow(text: "Loading matchup…")
                }
            }
        }
    }
}

// MARK: - Pieces

/// "Ahri vs Yasuo", where they meet and whether the opponent is known or a prediction. Collapsed in the
/// Game Plan it carries the one-line result instead.
private struct MatchupHeader: View {
    @Environment(\.overlayScale) private var scale
    let mine: Int
    let opponent: LaneOpponent
    let matchup: LaneMatchup?
    let collapsible: Bool
    let isOpen: Bool

    var body: some View {
        let myName = DataDragon.shared.champion(mine)?.name ?? ""
        let theirName = DataDragon.shared.champion(opponent.champion)?.name ?? ""
        InsetRow(minHeight: 52) {
            HStack(spacing: -6 * scale) {
                Avatar(champion: mine, size: 36)
                Avatar(champion: opponent.champion, size: 36)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("\(myName) vs \(theirName)").sfont(15, .semibold)
                Text(subtitle(matchup, isOpen: isOpen, myName: myName, theirName: theirName))
                    .sfont(11)
                    .foregroundStyle(Palette.secondaryLabel)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            switch opponent.certainty {
            case .known:
                Label("Known", systemImage: "checkmark.circle").sfont(11).foregroundStyle(Palette.secondaryLabel)
                    .help("The game or the client says who is in this lane")
            case .predicted:
                Label("Predicted", systemImage: "questionmark.circle").sfont(11).foregroundStyle(Palette.secondaryLabel)
                    .help("Worked out from the enemy picks and where each champion is usually played")
            }
            if collapsible {
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.tertiaryLabel)
            }
        }
        .contentShape(Rectangle())
    }

    private func subtitle(_ matchup: LaneMatchup?, isOpen: Bool, myName: String, theirName: String) -> String {
        let place = opponent.position.label
        guard collapsible, !isOpen, let matchup, let line = matchup.summary(mine: myName, theirs: theirName) else { return place }
        return "\(place) · \(line)"
    }
}

/// Everything under the header: who usually wins, runes, core items, spells and skill order, and (before the
/// game starts) the guide's tip.
private struct MatchupBody: View {
    @Environment(\.overlayScale) private var scale
    let matchup: LaneMatchup
    let live: Bool
    /// The opponent's champion in this lane, from OP.GG's page for it: what they usually build, not what they have.
    var opponentBuild: ChampionMeta?

    var body: some View {
        let myName = DataDragon.shared.champion(matchup.myChampion)?.name ?? ""
        let theirName = DataDragon.shared.champion(matchup.opponent)?.name ?? ""

        winnerRow(myName, theirName)
        if let page = matchup.runes {
            RowDivider()
            runesRow(page)
        }
        ForEach(Array(matchup.core.prefix(2).enumerated()), id: \.offset) { index, set in
            RowDivider()
            coreRow(index == 0 ? "Core" : "Or", set)
        }
        if let spells = matchup.spells, let ids = spells.ids, !ids.isEmpty {
            RowDivider()
            spellsRow(spells, ids)
        }
        if !matchup.skillMaxOrder.isEmpty {
            RowDivider()
            InsetRow {
                label("Max order")
                Spacer()
                KeycapRow(keys: matchup.skillMaxOrder, spacing: 4)
            }
        }
        if let theirs = opponentBuild, !(theirs.core?.items ?? []).isEmpty {
            RowDivider()
            opponentRow(theirName, theirs)
        }
        // Advice: only before the game's live data starts (Draft, loading screen), never once the game is on.
        if !live, matchup.playStyle != nil || matchup.opponentTip != nil {
            RowDivider()
            tipRow(theirName)
        }
    }

    private func label(_ title: String) -> some View {
        Text(title).sfont(13).foregroundStyle(Palette.secondaryLabel).frame(width: 76 * scale, alignment: .leading)
    }

    private func winnerRow(_ myName: String, _ theirName: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Who usually wins").sfont(13, .semibold)
                Spacer()
                if let rate = matchup.headToHeadWinRate {
                    HStack(spacing: 5) {
                        Text(myName).sfont(11).foregroundStyle(Palette.secondaryLabel)
                        RatedPercent(value: rate, games: matchup.headToHeadGames ?? 0)
                        Text("·").sfont(11).foregroundStyle(Palette.tertiaryLabel)
                        Text(theirName).sfont(11).foregroundStyle(Palette.secondaryLabel)
                        Text(Format.percent(1 - rate)).font(.numeral(13 * scale))
                    }
                } else {
                    Text("No games between them in this lane").sfont(11).foregroundStyle(Palette.secondaryLabel)
                }
            }
            if let rate = matchup.headToHeadWinRate {
                WinSplitBar(mine: rate)
            }
            HStack(spacing: 14) {
                if let games = matchup.headToHeadGames {
                    Text("\(Format.grouped(games)) games").sfont(11).monospacedDigit()
                }
                if let edge = advantage(matchup.laneAdvantage, myName, theirName) {
                    Text("Lane edge: \(edge)").sfont(11)
                }
                if let edge = advantage(matchup.soloKillAdvantage, myName, theirName), matchup.soloKillAdvantage != .even {
                    Text("Solo kills: \(edge)").sfont(11)
                }
            }
            .foregroundStyle(Palette.secondaryLabel)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func advantage(_ advantage: LaneAdvantage, _ myName: String, _ theirName: String) -> String? {
        switch advantage {
        case .me: myName
        case .opponent: theirName
        case .even: "even"
        case .unknown: nil
        }
    }

    private func runesRow(_ page: OPRunePage) -> some View {
        InsetRow(minHeight: 44) {
            label("Runes")
            if let keystone = page.keystone { RuneIcon(id: keystone, size: 28 * scale) }
            VStack(alignment: .leading, spacing: 1) {
                if let keystone = page.keystone { Text(DataDragon.shared.runeName(keystone)).sfont(13) }
                HStack(spacing: 4) {
                    ForEach([page.primaryPageId, page.secondaryPageId].compactMap { $0 }, id: \.self) { tree in
                        RuneIcon(id: tree, size: 12 * scale)
                    }
                    Text([page.primaryPageId, page.secondaryPageId].compactMap { $0 }.map { DataDragon.shared.runeName($0) }.joined(separator: " + "))
                        .sfont(11)
                        .foregroundStyle(Palette.secondaryLabel)
                }
            }
            Spacer()
            record(win: page.winRate, games: page.play)
        }
    }

    private func coreRow(_ title: String, _ set: OPItemSet) -> some View {
        InsetRow(minHeight: 40) {
            label(title)
            HStack(spacing: 6) {
                ForEach(Array(set.items.enumerated()), id: \.offset) { ItemIcon(id: $0.element, size: 26) }
            }
            Spacer()
            record(win: set.winRate, games: set.play)
        }
    }

    private func spellsRow(_ spells: OPSpellSet, _ ids: [Int]) -> some View {
        InsetRow {
            label("Spells")
            HStack(spacing: 4) { ForEach(ids, id: \.self) { SpellIcon(spell: DataDragon.shared.spell($0)) } }
            Text(ids.compactMap { DataDragon.shared.spell($0)?.name }.joined(separator: " + ")).sfont(13)
            Spacer()
            record(win: OPStat.rate(win: spells.win, play: spells.play), games: spells.play)
        }
    }

    /// The opponent's usual keystone, core items and spells. A statistic about their champion, so it stays up in game.
    private func opponentRow(_ theirName: String, _ meta: ChampionMeta) -> some View {
        let items: [Int] = meta.core?.items ?? []
        let spells: [Int] = meta.spells?.ids ?? []
        let keystone: Int? = meta.runes?.keystone
        var spoken: [String] = items.compactMap { DataDragon.shared.item($0)?.name }
        if let keystone { spoken.insert(DataDragon.shared.runeName(keystone), at: 0) }
        return InsetRow(minHeight: 44) {
            label("Their build")
            if let keystone {
                RuneIcon(id: keystone, size: 26 * scale)
                    .help("\(theirName)'s usual keystone: \(DataDragon.shared.runeName(keystone))")
            }
            HStack(spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { ItemIcon(id: $0.element, size: 26) }
            }
            if !spells.isEmpty {
                HStack(spacing: 4) {
                    ForEach(spells, id: \.self) { SpellIcon(spell: DataDragon.shared.spell($0), size: 20) }
                }
                .padding(.leading, 6 * scale)
            }
            Spacer()
            // How common the build is, not how it does: their win rate would read as good news in your colours.
            VStack(alignment: .trailing, spacing: 1) {
                if let rate = meta.core?.pickRate {
                    Text("\(Format.percent(rate)) pick").font(.numeral(13 * scale, .regular))
                }
                if let games = meta.core?.play {
                    Text("\(Format.grouped(games)) games").sfont(10).foregroundStyle(Palette.secondaryLabel)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(theirName) usually builds \(spoken.joined(separator: ", "))")
    }

    private func record(win: Double?, games: Int?) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            RatedPercent(value: win, games: games ?? 0, size: 13)
            if let games { Text("\(Format.grouped(games)) games").sfont(10).foregroundStyle(Palette.secondaryLabel) }
        }
    }

    private func tipRow(_ theirName: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let style = matchup.playStyle.nonEmpty {
                HStack(spacing: 6) {
                    Text("Suggested style").sfont(11).foregroundStyle(Palette.secondaryLabel)
                    // OP.GG's styles are "aggressive", "defensive" and "even"; the last reads oddly as a style.
                    Text(style.lowercased() == "even" ? "Balanced" : style.capitalizedFirst).sfont(13, .semibold)
                }
            }
            if let tip = matchup.opponentTip.nonEmpty {
                Label {
                    Text(tip).sfont(12).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lightbulb").sfont(12).foregroundStyle(Palette.secondaryLabel)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Your champion's share of the head-to-head against the opponent's, as a thin bar (the percentages carry the numbers).
private struct WinSplitBar: View {
    @Environment(\.overlayScale) private var scale
    let mine: Double

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 1) {
                Color.accentColor.frame(width: max(proxy.size.width * min(max(mine, 0), 1) - 0.5, 0))
                Palette.tertiaryLabel.opacity(0.5)
            }
        }
        .frame(height: 6 * scale)
        .clipShape(RoundedRectangle(cornerRadius: 1.5))
        .accessibilityHidden(true)
    }
}

extension LaneMatchup {
    /// "Ahri wins 52% of 1,266 games · lane even", for a collapsed card and the Lanes tile.
    @MainActor
    func summary(mine: String, theirs: String) -> String? {
        guard let rate = headToHeadWinRate else { return nil }
        var parts = ["\(mine) wins \(Format.percent(rate))" + (headToHeadGames.map { " of \(Format.grouped($0)) games" } ?? "")]
        switch laneAdvantage {
        case .me: parts.append("lane edge \(mine)")
        case .opponent: parts.append("lane edge \(theirs)")
        case .even: parts.append("even lane")
        case .unknown: break
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Lanes tile

/// One line for the Lanes tile at the loading screen: your lane's head-to-head and who has the edge. Gone once
/// the game is live (the strip never gives advice, and the tile has its own rows by then).
struct LaneMatchupStrip: View {
    @Environment(GameMonitor.self) private var monitor
    @Environment(MetaStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.overlayScale) private var scale

    var body: some View {
        if monitor.live == nil, settings.showMatchupCard, monitor.gameMode.isRift, let mine = monitor.myChampionId,
           let opponent = LanePrediction.laneOpponent(monitor, store) {
            let load = store.matchup(mine, opponent.champion, opponent.position)
            VStack(alignment: .leading, spacing: 4 * scale) {
                Hairline()
                HStack(spacing: 6 * scale) {
                    Avatar(champion: mine, size: 20, ally: true)
                    Text("vs").sfont(11).foregroundStyle(Palette.secondaryLabel)
                    Avatar(champion: opponent.champion, size: 20, ally: false)
                    content(mine, opponent, load)
                }
            }
            .task(id: "\(mine)|\(opponent.champion)|\(opponent.position.rawValue)") {
                await store.ensureMatchup(mine, opponent.champion, opponent.position)
            }
        }
    }

    @ViewBuilder private func content(_ mine: Int, _ opponent: LaneOpponent, _ load: MetaLoad<LaneMatchup>?) -> some View {
        switch load {
        case .loaded(let matchup)?:
            if let rate = matchup.headToHeadWinRate {
                RatedPercent(value: rate, games: matchup.headToHeadGames ?? 0, size: 12)
                if let games = matchup.headToHeadGames {
                    Text("\(Format.grouped(games)) games").sfont(10.5).monospacedDigit().foregroundStyle(Palette.secondaryLabel).lineLimit(1)
                }
                Spacer(minLength: 2 * scale)
                // The tile is 360 pt wide, so the lane edge stays short.
                switch matchup.laneAdvantage {
                case .me: edge("Edge: you")
                case .opponent: edge("Edge: them")
                case .even: edge("Even lane")
                case .unknown: EmptyView()
                }
            } else {
                Text("No data for this matchup").sfont(10.5).foregroundStyle(Palette.secondaryLabel)
            }
        case .failed?:
            Text("No matchup data").sfont(10.5).foregroundStyle(Palette.secondaryLabel)
        default:
            ProgressView().controlSize(.mini).tint(.white)
        }
    }

    private func edge(_ text: String) -> some View {
        Text(text).sfont(10.5).foregroundStyle(Palette.secondaryLabel).lineLimit(1).minimumScaleFactor(0.8)
    }
}
