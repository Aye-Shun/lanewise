import SwiftUI

/// The first part of the Progress screen: your win rate by day for the last eight weeks, and a skill radar of how your
/// last 20 games graded. Loads up to three pages of match history when the screen opens (shared with the other
/// sections), and nothing before.
struct CalendarRadarSection: View {
    @Environment(GameMonitor.self) private var monitor
    @Environment(MatchHistoryStore.self) private var store
    @State private var selected: Date?

    var body: some View {
        // The log holds every account's games on this Mac; the calendar is the signed-in account's, like the history.
        let account: String? = SessionStore.shared.isDemo ? nil : monitor.me?.puuid
        let calendar = WinCalendar(history: store.games, session: SessionStore.shared.games.filter { $0.belongs(to: account) })
        HStack(alignment: .top, spacing: 20) {
            calendarSection(calendar).frame(maxWidth: .infinity, alignment: .topLeading)
            radarSection.frame(width: 300, alignment: .topLeading)
        }
        .task(id: monitor.me?.puuid ?? monitor.status.debugName) {
            await ProgressHistory.load(store, atLeast: ChampionPoolView.gamesToLoad)  // one refresh, shared with the other sections
            await GameGrade.ensureRoles(for: store.games)  // games with no position are graded on the champion's usual role
        }
    }

    // MARK: - Calendar

    private func calendarSection(_ calendar: WinCalendar) -> some View {
        let total = calendar.total
        let detailDay = selected ?? calendar.latestDay
        return InsetSection(
            "Win rate by day",
            trailing: total.games > 0 ? "\(total.games) games · \(Format.percent(total.winRate))" : nil,
            footer: "A day runs from 5 AM, like Today in the menu bar. It counts the games Lanewise could load (your last 60) and, further back, the games it recorded itself."
        ) {
            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    Color.clear.frame(width: 38, height: 1)
                    ForEach(Array(calendar.weekdayNames.enumerated()), id: \.offset) { _, name in
                        Text(name).font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel).frame(maxWidth: .infinity)
                    }
                }
                ForEach(Array(calendar.weeks.enumerated()), id: \.offset) { _, week in
                    HStack(spacing: 4) {
                        Text(week[0].formatted(.dateTime.month(.abbreviated).day()))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(Palette.secondaryLabel)
                            .frame(width: 38, alignment: .trailing)
                        ForEach(week, id: \.self) { day in
                            DayCell(day: day, tally: calendar.tally(day), isFuture: day > calendar.today, isToday: day == calendar.today,
                                    isSelected: day == detailDay) {
                                selected = day
                            }
                        }
                    }
                }
                HStack(spacing: 6) {
                    Spacer()
                    Text("Lost more").font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel)
                    ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { rate in
                        RoundedRectangle(cornerRadius: 2, style: .continuous).fill(DayCell.color(rate)).frame(width: 14, height: 10)
                    }
                    Text("Won more").font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel)
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Palette.separator).frame(width: 14, height: 10).padding(.leading, 8)
                    Text("No games").font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel)
                }
                .padding(.top, 4)
            }
            .padding(10)
            RowDivider(inset: 0)
            InsetRow(minHeight: 36) {
                Text(detailText(for: detailDay, calendar)).font(.system(size: 12)).monospacedDigit()
                Spacer()
            }
            if calendar.total.games == 0 {
                RowDivider(inset: 0)
                if store.isLoading {
                    LoadingRow(text: "Loading match history…")
                } else {
                    InsetRow {
                        Text(store.error ?? (monitor.status == .searching
                                             ? "Open League of Legends to load your games. Days you play while Lanewise is running are kept here."
                                             : "No games yet."))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.secondaryLabel)
                    }
                }
            }
        }
    }

    /// "Mon, Oct 13 · 2 wins, 1 loss (67%) · +21 LP".
    private func detailText(for day: Date?, _ calendar: WinCalendar) -> String {
        guard let day else { return "Select a day to see its games." }
        let date = day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        guard let tally = calendar.tally(day), tally.games > 0 else { return "\(date) · no games" }
        return "\(date) · \(tally.record(withRate: true))"
    }

    // MARK: - Radar

    private var radarGames: [HistoryGame] {
        Array(store.games.filter { GameGrade.isGradable($0) }.prefix(20))
    }

    private var radarSection: some View {
        let details = store.details.compactMapValues(\.value)
        let recent = radarGames
        let averages = GameGrade.averages(of: recent, details: details, hasVision: store.hasVisionScore)
        let earlier = Array(store.games.filter { GameGrade.isGradable($0) }.dropFirst(20).prefix(20))
        let before = earlier.count >= 10
            ? Dictionary(uniqueKeysWithValues: GameGrade.averages(of: earlier, details: details, hasVision: store.hasVisionScore, minimum: 5).map { ($0.kind, $0.score) })
            : [:]
        let drawsEarlier = before.count == averages.count && averages.allSatisfy { before[$0.kind] != nil }
        return InsetSection(
            "Skill radar",
            trailing: recent.isEmpty ? nil : "Last \(recent.count) games",
            footer: "Each axis is how your games graded on average: the rings are C, B, A and S. Teamplay (kill participation) needs each game's details, so it appears once enough of them are loaded."
                + (drawsEarlier ? " The dashed line is the games before those (up to 20)." : "")
        ) {
            if averages.count >= 3 {
                SkillRadar(axes: averages, earlier: drawsEarlier ? before : [:])
                    .frame(height: 250)
                ForEach(averages, id: \.kind) { average in
                    RowDivider()
                    InsetRow(minHeight: 40) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(average.kind.name).font(.system(size: 13, weight: .medium))
                            Text("Average " + Self.averageText(average)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
                        }
                        Spacer(minLength: 4)
                        if let previous = before[average.kind], abs(average.score - previous) >= 0.04 {
                            let better = average.score > previous
                            Image(systemName: better ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(better ? Palette.positive : Palette.negative)
                                .help(better ? "Better than your 20 games before" : "Lower than your 20 games before")
                        }
                        GradeBadge(letter: average.letter, size: 24)
                    }
                }
            } else if store.isLoading && store.games.isEmpty {
                LoadingRow(text: "Loading match history…")
            } else {
                InsetRow(minHeight: 60) {
                    Text(radarEmptyText)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var radarEmptyText: String {
        if store.games.isEmpty {
            if let error = store.error { return error }
            if monitor.status == .searching { return "Open League of Legends to load your recent games, and your radar fills in." }
        }
        return "Play a few more ranked, normal or ARAM games and your radar fills in. It needs at least five graded games."
    }

    private static func averageText(_ average: GameGrade.Average) -> String {
        average.kind == .survival ? String(format: "%.1f deaths", average.value) : GameGrade.Facet.text(average.value, average.kind)
    }
}

// MARK: - Calendar data

/// Wins and losses by gaming day. Games come from the loaded match history, plus the games `SessionStore` recorded from
/// before the oldest of those, so the calendar reaches back further than the history pages do. A day runs from 5 AM.
struct WinCalendar {
    struct Tally {
        var wins = 0
        var losses = 0
        /// LP of the games that reported it, and how many did.
        var lp = 0
        var lpGames = 0

        var games: Int { wins + losses }
        var winRate: Double? { games > 0 ? Double(wins) / Double(games) : nil }

        /// "2 wins, 1 loss (67%) · +21 LP"; the LP only counts the games that reported it, and says so when that's not all.
        func record(withRate rate: Bool) -> String {
            var text = "\(wins) \(wins == 1 ? "win" : "wins"), \(losses) \(losses == 1 ? "loss" : "losses")"
            if rate, let winRate { text += " (\(Format.percent(winRate)))" }
            if lpGames > 0 {
                let lp = "\(self.lp < 0 ? "−" : "+")\(abs(self.lp)) LP"
                text += " · " + (lpGames == games ? lp : "\(lp) in \(lpGames) of \(games) games")
            }
            return text
        }
    }

    static let weekCount = 8

    private let calendar = Calendar.current
    let today: Date
    /// Oldest week first; each is seven days starting on the locale's first weekday.
    let weeks: [[Date]]
    private let tallies: [Date: Tally]

    init(history: [HistoryGame], session: [SessionStore.Game], now: Date = Date()) {
        let calendar = Calendar.current
        func day(_ date: Date) -> Date { calendar.startOfDay(for: date.addingTimeInterval(-5 * 3600)) }
        today = day(now)
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        weeks = (0..<Self.weekCount).map { index in
            let start = calendar.date(byAdding: .weekOfYear, value: index - (Self.weekCount - 1), to: thisWeek) ?? thisWeek
            return (0..<7).map { calendar.date(byAdding: .day, value: $0, to: start) ?? start }
        }

        let lpByGame = Dictionary(session.compactMap { game in game.lpDelta.map { (game.id, $0) } }, uniquingKeysWith: { first, _ in first })
        var games = history.filter { !$0.isRemake }.map {
            (ended: $0.createdAt.addingTimeInterval(Double($0.durationSeconds)), win: $0.me.win, lp: lpByGame[$0.gameId])
        }
        let known = Set(history.map(\.gameId))
        let oldest = history.map(\.createdAt).min()
        games += session
            .filter { game in !game.remake && !known.contains(game.id) && (oldest.map { game.endedAt < $0 } ?? true) }
            .map { (ended: $0.endedAt, win: $0.win, lp: $0.lpDelta) }

        var tallies: [Date: Tally] = [:]
        for game in games {
            var tally = tallies[day(game.ended)] ?? Tally()
            if game.win { tally.wins += 1 } else { tally.losses += 1 }
            if let lp = game.lp {
                tally.lp += lp
                tally.lpGames += 1
            }
            tallies[day(game.ended)] = tally
        }
        self.tallies = tallies
    }

    func tally(_ day: Date) -> Tally? { tallies[day] }

    /// Everything inside the eight weeks.
    var total: Tally {
        let first = weeks.first?.first ?? today
        return tallies.filter { $0.key >= first && $0.key <= today }.values.reduce(into: Tally()) {
            $0.wins += $1.wins
            $0.losses += $1.losses
        }
    }

    /// The newest day that has games.
    var latestDay: Date? {
        tallies.filter { $0.value.games > 0 && $0.key <= today }.keys.max()
    }

    var weekdayNames: [String] {
        let symbols = calendar.shortStandaloneWeekdaySymbols
        return (0..<7).map { symbols[(calendar.firstWeekday - 1 + $0) % 7] }
    }
}

/// One day: tinted by win rate, with the record as numbers so color isn't the only signal.
private struct DayCell: View {
    let day: Date
    let tally: WinCalendar.Tally?
    let isFuture: Bool
    let isToday: Bool
    let isSelected: Bool
    let action: () -> Void

    /// Red below 50%, green above, a neutral gray at exactly 50%; stronger the further from 50%.
    static func color(_ rate: Double) -> Color {
        let strength = min(abs(rate - 0.5) / 0.5, 1)
        guard strength > 0.01 else { return Palette.tertiaryLabel.opacity(0.35) }
        return (rate > 0.5 ? Palette.positive : Palette.negative).opacity(0.22 + 0.5 * strength)
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(fill)
                if let tally, tally.games > 0 {
                    Text("\(tally.wins)–\(tally.losses)").font(.numeral(10, .medium)).foregroundStyle(Palette.label)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2)
                } else if isToday {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Palette.label.opacity(0.45), lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
        .opacity(isFuture ? 0.35 : 1)
        .help(helpText)
        .accessibilityLabel(isFuture ? "\(dateText): future day" : helpText)
    }

    private var fill: Color {
        guard let tally, let rate = tally.winRate else { return Palette.separator }
        return Self.color(rate)
    }

    private var dateText: String { day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }

    private var helpText: String {
        guard let tally, tally.games > 0 else { return isFuture ? "" : "\(dateText): no games" }
        return "\(dateText): \(tally.record(withRate: false))"
    }
}

// MARK: - Radar

/// A radar (spider) chart of the facets' average scores, drawn with paths. The rings are the C, B, A and S lines; the
/// dashed shape is the 20 games before, when there are enough of them.
private struct SkillRadar: View {
    let axes: [GameGrade.Average]
    let earlier: [GameGrade.Kind: Double]

    private let rings: [(score: Double, letter: String)] = [(0.3, "C"), (0.5, "B"), (0.7, "A"), (0.9, "S")]

    var body: some View {
        GeometryReader { proxy in
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            let radius = min(proxy.size.width / 2 - 56, proxy.size.height / 2 - 48)
            ZStack {
                ForEach(rings, id: \.score) { ring in
                    polygon(center, radius, scores: Array(repeating: ring.score, count: axes.count))
                        .stroke(Palette.tertiaryLabel.opacity(0.35), lineWidth: 1)
                    Text(ring.letter)
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(Palette.tertiaryLabel)
                        .position(x: center.x + 7, y: center.y - radius * ring.score + 1)
                }
                ForEach(0..<axes.count, id: \.self) { index in
                    Path { path in
                        path.move(to: center)
                        path.addLine(to: point(center, radius, index, 1))
                    }
                    .stroke(Palette.tertiaryLabel.opacity(0.35), lineWidth: 1)
                }
                if earlier.count == axes.count, axes.allSatisfy({ earlier[$0.kind] != nil }) {
                    polygon(center, radius, scores: axes.map { earlier[$0.kind] ?? 0 })
                        .stroke(Palette.secondaryLabel, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
                polygon(center, radius, scores: axes.map(\.score))
                    .fill(Color.accentColor.opacity(0.22))
                polygon(center, radius, scores: axes.map(\.score))
                    .stroke(Color.accentColor, lineWidth: 2)
                ForEach(Array(axes.enumerated()), id: \.offset) { index, axis in
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                        .position(point(center, radius, index, axis.score))
                    VStack(spacing: 0) {
                        Text(axis.kind.name).font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel)
                        Text(axis.letter.label).font(.numeral(12, .bold)).foregroundStyle(axis.letter.color)
                    }
                    .position(point(center, radius + 26, index, 1))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Skill radar: " + axes.map { "\($0.kind.name) \($0.letter.label)" }.joined(separator: ", "))
    }

    private func point(_ center: CGPoint, _ radius: CGFloat, _ index: Int, _ score: Double) -> CGPoint {
        let angle = -Double.pi / 2 + 2 * Double.pi * Double(index) / Double(axes.count)
        return CGPoint(x: center.x + CGFloat(cos(angle) * score) * radius, y: center.y + CGFloat(sin(angle) * score) * radius)
    }

    private func polygon(_ center: CGPoint, _ radius: CGFloat, scores: [Double]) -> Path {
        Path { path in
            for (index, score) in scores.enumerated() {
                let corner = point(center, radius, index, min(max(score, 0.04), 1))
                index == 0 ? path.move(to: corner) : path.addLine(to: corner)
            }
            path.closeSubpath()
        }
    }
}
