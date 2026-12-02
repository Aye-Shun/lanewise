import SwiftUI

/// The top of the Progress screen: your position on the ranked ladder over your recent ranked games, worked back from
/// your rank now with the LP change Lanewise recorded after each game (`LPHistory`). It reads what is already on this
/// Mac and asks for nothing.
struct LPGraphSection: View {
    @State private var queue = LPHistory.soloQueue

    var body: some View {
        let games = SessionStore.shared.games
        let hasSolo = Self.hasGames(games, LPHistory.soloQueue)
        let hasFlex = Self.hasGames(games, LPHistory.flexQueue)
        let shown = Self.shownQueue(queue, hasSolo: hasSolo, hasFlex: hasFlex)
        let rank: RankInfo? = shown == LPHistory.flexQueue ? AccountStore.shared.flexRank : AccountStore.shared.soloRank
        let history = LPHistory(games: games, queue: shown, current: rank)
        InsetSection("LP over time", trailing: trailing(history),
                     footer: "Worked back from your rank now with the LP change Lanewise recorded after each ranked game (it keeps your last 300 games). Games played while Lanewise wasn't running aren't in it.",
                     accessory: {
            if hasSolo && hasFlex {
                Picker("Queue", selection: $queue) {
                    Text("Solo/Duo").tag(LPHistory.soloQueue)
                    Text("Flex").tag(LPHistory.flexQueue)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
        }) {
            if history.isEmpty {
                InsetRow {
                    Image(systemName: "chart.line.uptrend.xyaxis").font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
                    Text("Play a ranked game with Lanewise running and your LP shows up here, game by game.")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.secondaryLabel)
                }
            } else {
                LPChart(history: history)
                    .frame(height: 200)
                    .padding(.horizontal, 10)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                RowDivider(inset: 0)
                InfoStrip(cells: cells(history))
            }
        }
    }

    private static func hasGames(_ games: [SessionStore.Game], _ queue: Int) -> Bool {
        games.contains { $0.queueId == queue && !$0.remake && $0.lpDelta != nil }
    }

    /// The chosen queue, unless only the other one has games.
    private static func shownQueue(_ chosen: Int, hasSolo: Bool, hasFlex: Bool) -> Int {
        if chosen == LPHistory.flexQueue { return hasFlex || !hasSolo ? LPHistory.flexQueue : LPHistory.soloQueue }
        return hasSolo || !hasFlex ? LPHistory.soloQueue : LPHistory.flexQueue
    }

    private func trailing(_ history: LPHistory) -> String? {
        guard !history.isEmpty else { return nil }
        let count = history.points.count
        return "Last \(count) ranked \(count == 1 ? "game" : "games")"
    }

    private func cells(_ history: LPHistory) -> [InfoStrip.Cell] {
        var cells: [InfoStrip.Cell] = []
        if history.isAbsolute {
            cells.append(.init(value: AnyView(rankText(history.end)), label: "Now"))
        }
        let net = history.net
        var netGlyph: String?
        var netColor: Color = Palette.label
        if net > 0 {
            netGlyph = "arrowtriangle.up.fill"
            netColor = Palette.positive
        } else if net < 0 {
            netGlyph = "arrowtriangle.down.fill"
            netColor = Palette.negative
        }
        let netText = glyphText("\(abs(net)) LP", glyph: netGlyph, size: 17).foregroundStyle(netColor)
        cells.append(.init(value: AnyView(netText), label: "Net over these games"))
        if history.isAbsolute {
            cells.append(.init(value: AnyView(rankText(history.highest)), label: "Highest"))
            cells.append(.init(value: AnyView(rankText(history.lowest)), label: "Lowest"))
        } else {
            let wins = history.points.filter(\.win).count
            cells.append(.init(value: AnyView(Text("\(wins)–\(history.points.count - wins)").font(.numeral(17))), label: "Record"))
        }
        return cells
    }

    /// "Gold I" over "43 LP".
    private func rankText(_ ladderPoints: Int) -> some View {
        let rank = LPHistory.rank(at: ladderPoints)
        return VStack(spacing: 0) {
            Text(rank.title).font(.system(size: 14, weight: .semibold))
            Text("\(rank.lp) LP").font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
        }
    }
}

/// The line itself: one point per ranked game, oldest on the left, with a line across at every division (or every
/// round step of LP). A win is a filled dot and a loss a ring, so the two don't differ by colour alone.
private struct LPChart: View {
    let history: LPHistory

    private static let labelWidth: CGFloat = 36
    private static let footerHeight: CGFloat = 18

    var body: some View {
        let low = Double(history.lowest)
        let high = Double(history.highest)
        let pad = max((high - low) * 0.12, 14)
        let bottom = low - pad
        let top = high + pad
        let lines = LPHistory.gridLines(lowest: Int(bottom.rounded(.up)), highest: Int(top.rounded(.down)))
        GeometryReader { proxy in
            let plot = CGRect(x: Self.labelWidth, y: 4, width: max(proxy.size.width - Self.labelWidth - 8, 10),
                              height: max(proxy.size.height - Self.footerHeight - 4, 10))
            let spots = positions(plot, bottom: bottom, top: top)
            ZStack(alignment: .topLeading) {
                ForEach(lines, id: \.self) { value in
                    let y = height(Double(value), plot, bottom: bottom, top: top)
                    Path { path in
                        path.move(to: CGPoint(x: plot.minX, y: y))
                        path.addLine(to: CGPoint(x: plot.maxX, y: y))
                    }
                    .stroke(Palette.separator, lineWidth: 1)
                    Text(lineLabel(value))
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondaryLabel)
                        .frame(width: Self.labelWidth - 6, alignment: .trailing)
                        .position(x: (Self.labelWidth - 6) / 2, y: y)
                }
                Path { path in
                    path.move(to: spots.start)
                    for spot in spots.games { path.addLine(to: spot) }
                }
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                ForEach(Array(history.points.enumerated()), id: \.element.id) { index, point in
                    dot(point).position(spots.games[index])
                }
                footer(plot)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
    }

    /// Where the line starts (before the first game) and where each game sits, left to right.
    private func positions(_ plot: CGRect, bottom: Double, top: Double) -> (start: CGPoint, games: [CGPoint]) {
        let count = history.points.count
        let step = plot.width / CGFloat(max(count, 1))
        let start = CGPoint(x: plot.minX, y: height(Double(history.start), plot, bottom: bottom, top: top))
        var games: [CGPoint] = []
        for (index, point) in history.points.enumerated() {
            games.append(CGPoint(x: plot.minX + step * CGFloat(index + 1), y: height(Double(point.after), plot, bottom: bottom, top: top)))
        }
        return (start, games)
    }

    private func height(_ value: Double, _ plot: CGRect, bottom: Double, top: Double) -> CGFloat {
        let share = (value - bottom) / max(top - bottom, 1)
        return plot.maxY - CGFloat(share) * plot.height
    }

    /// A division's short name where it starts ("G1"), or the running total ("+100").
    private func lineLabel(_ value: Int) -> String {
        if history.isAbsolute { return LPHistory.shortRank(at: value) }
        return value > 0 ? "+\(value)" : "\(value)"
    }

    private func dot(_ point: LPHistory.Point) -> some View {
        let size: CGFloat = history.points.count > 40 ? 5 : 7
        return ZStack {
            if point.win {
                Circle().fill(Palette.positive)
            } else {
                Circle().fill(Palette.group)
                Circle().strokeBorder(Palette.negative, lineWidth: 1.5)
            }
        }
        .frame(width: size, height: size)
        .help(tooltip(point))
    }

    private func tooltip(_ point: LPHistory.Point) -> String {
        let change = point.delta >= 0 ? "+\(point.delta)" : "−\(abs(point.delta))"
        var text = "\(point.win ? "Win" : "Loss") · \(change) LP"
        if history.isAbsolute {
            let rank = LPHistory.rank(at: point.after)
            text += " · \(rank.title) \(rank.lp) LP"
        }
        return text + " · " + point.endedAt.formatted(.dateTime.month(.abbreviated).day())
    }

    /// The dates of the first and the newest game, under the ends of the line.
    private func footer(_ plot: CGRect) -> some View {
        let first = history.points.first?.endedAt
        let last = history.points.last?.endedAt
        return HStack {
            Text(first.map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? "")
            Spacer()
            Text(last.map { Format.relative($0) } ?? "")
        }
        .font(.system(size: 10))
        .foregroundStyle(Palette.secondaryLabel)
        .frame(width: plot.width)
        .position(x: plot.midX, y: plot.maxY + Self.footerHeight / 2 + 2)
    }

    private var summary: String {
        let net = history.net
        let games = history.points.count
        var text = "LP over your last \(games) ranked games: \(net >= 0 ? "up" : "down") \(abs(net))"
        if history.isAbsolute {
            let now = LPHistory.rank(at: history.end)
            text += ", now \(now.title) \(now.lp) LP"
        }
        return text
    }
}
