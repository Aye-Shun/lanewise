import SwiftUI

// A finished game laid out in time, from the timeline saved when it ended (kills, objectives, ⌃⇧B bookmarks and the
// item-gold lead each minute). Facts only: what happened and when.

// MARK: - Entries as text and symbols

private extension LiveEventLog.Entry {
    var isKill: Bool { kind == .championKill || kind == .firstBlood }
    var isObjective: Bool { [.dragon, .elder, .baron, .herald, .horde, .turret, .inhibitor, .ace].contains(kind) }
    /// Kills and deaths of yours, objectives and bookmarks; everything but the other players' kills.
    var isKeyMoment: Bool { (isKill && involvesMe) || isObjective || kind == .bookmark }

    /// An objective the enemy took is the outline of the glyph, so the team isn't told by colour alone.
    var symbol: String {
        isObjective && byAlly == false ? filledSymbol.replacingOccurrences(of: ".fill", with: "") : filledSymbol
    }

    private var filledSymbol: String {
        switch kind {
        case .championKill, .firstBlood: isMyKill ? "arrowtriangle.up.fill" : isMyDeath ? "arrowtriangle.down.fill" : involvesMe ? "diamond.fill" : "circle.fill"
        case .dragon: "flame.fill"
        case .elder: "flame.circle.fill"
        case .baron: "crown.fill"
        case .herald: "eye.fill"
        case .horde: "ladybug.fill"
        case .turret: "building.columns.fill"
        case .inhibitor, .inhibRespawned: "hexagon.fill"
        case .ace: "bolt.fill"
        case .bookmark: "bookmark.fill"
        case .gameEnd, .other: "flag.fill"
        }
    }

    /// Your good moments green, bad ones red; objectives by who took them.
    var color: Color {
        if kind == .bookmark { return .accentColor }
        if isKill && involvesMe { return isMyDeath ? Palette.negative : isMyKill ? Palette.positive : Palette.secondaryLabel }
        switch byAlly {
        case true?: return Palette.positive
        case false?: return Palette.negative
        case nil: return Palette.secondaryLabel
        }
    }

    @MainActor
    var text: String {
        func name(_ champion: Int?, fallback: String) -> String { DataDragon.shared.champion(champion)?.name ?? fallback }
        let team = byAlly == true ? "Your team" : byAlly == false ? "The enemy team" : "A team"
        let prefix = kind == .firstBlood ? "First blood: " : ""
        switch kind {
        case .championKill, .firstBlood:
            let victim = name(victimChampion, fallback: "a champion")
            let killer = name(killerChampion, fallback: "A minion or tower")
            if isMyKill { return "\(prefix)You killed \(victim)" }
            if isMyDeath { return "\(prefix)\(killer) killed you" }
            if involvesMe { return "\(prefix)You assisted: \(killer) killed \(victim)" }
            return "\(prefix)\(killer) killed \(victim)"
        case .dragon:
            let drake = dragonType.map { "\(Self.drakeName($0)) Drake" } ?? "a Dragon"
            if source == .manual { return "You marked \(drake)" }
            return "\(team) took \(drake)\(stolen ? " (stolen)" : "")"
        case .elder: return source == .manual ? "You marked Elder Dragon" : "\(team) took Elder Dragon\(stolen ? " (stolen)" : "")"
        case .baron: return source == .manual ? "You marked Baron" : "\(team) took Baron\(stolen ? " (stolen)" : "")"
        case .herald: return "\(team) took the Rift Herald"
        case .horde: return "\(team) took Void Grubs"
        case .turret: return "\(team) destroyed a turret"
        case .inhibitor: return "\(team) destroyed an inhibitor"
        case .inhibRespawned: return "An inhibitor respawned"
        case .ace: return byAlly == true ? "Your team aced the enemy" : "The enemy team aced yours"
        case .gameEnd: return byAlly == true ? "Victory" : byAlly == false ? "Defeat" : "Game ended"
        case .bookmark: return "Bookmark"
        case .other: return "Event"
        }
    }

    private static func drakeName(_ type: String) -> String {
        switch type.lowercased() {
        case "fire": "Infernal"
        case "earth": "Mountain"
        case "water": "Ocean"
        case "air": "Cloud"
        default: type.capitalized
        }
    }
}

// MARK: - Sections

/// The inspector's version, for a game that has a saved timeline.
struct GameTimelineSection: View {
    let gameId: Int

    var body: some View {
        // Read from the store (it caches) rather than in a task, so a game without a timeline adds no view at all and
        // the inspector has no gap where the section would be.
        if let timeline = TimelineStore.shared.timeline(for: gameId) {
            InsetSection("Timeline", trailing: Format.clock(timeline.duration)) {
                TimelineBody(timeline: timeline)
            }
        }
    }
}

/// A row on the post-game card that opens the timeline in place.
struct PostGameTimeline: View {
    let gameId: Int
    @State private var timeline: GameTimeline?
    @State private var expanded = false

    var body: some View {
        VStack(spacing: 0) {
            if let timeline {
                VStack(spacing: 0) {
                    RowDivider(inset: 0)
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                    } label: {
                        InsetRow(minHeight: 36) {
                            Image(systemName: "chart.xyaxis.line").foregroundStyle(Palette.secondaryLabel)
                            Text("Timeline").font(.system(size: 13))
                            Text("\(timeline.entries.filter(\.isKeyMoment).count) key moments")
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.secondaryLabel)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Palette.tertiaryLabel)
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(expanded ? "Hide the game timeline" : "Show the game timeline")
                    if expanded {
                        RowDivider(inset: 0)
                        TimelineBody(timeline: timeline)
                    }
                }
            }
        }
        .task(id: TimelineKey(gameId: gameId, saved: TimelineStore.shared.savedGameIds.contains(gameId))) {
            timeline = TimelineStore.shared.timeline(for: gameId)
        }
    }
}

/// Reloads when the game changes or its file appears (the timeline is saved when the game ends).
private struct TimelineKey: Hashable {
    let gameId: Int
    let saved: Bool
}

// MARK: - The timeline itself

/// The item-gold lead over time, then a lane each for your kills and deaths, the other kills, objectives and bookmarks, on
/// one time axis; below it the events as a list.
struct TimelineBody: View {
    let timeline: GameTimeline

    private enum Scope: String, CaseIterable, Identifiable {
        case lane = "You vs lane", team = "Team"
        var id: String { rawValue }
    }

    @State private var scope: Scope
    @State private var showEverything = false

    private let gutter: CGFloat = 58
    private let spacing: CGFloat = 8

    init(timeline: GameTimeline) {
        self.timeline = timeline
        _scope = State(initialValue: timeline.goldSamples.contains { $0.lead != nil } ? .lane : .team)
    }

    /// The time axis runs to the end of the game, or the last thing recorded.
    private var duration: Double {
        max(timeline.duration, timeline.entries.map(\.time).max() ?? 0, timeline.goldSamples.map(\.time).max() ?? 0, 60)
    }

    private var hasLane: Bool { timeline.goldSamples.contains { $0.lead != nil } }

    /// (time, lead) for the chosen scope.
    private var goldPoints: [(time: Double, lead: Double)] {
        timeline.goldSamples.compactMap { sample in
            switch scope {
            case .lane: sample.lead.map { (sample.time, Double($0)) }
            case .team: (sample.time, Double(sample.teamLead))
            }
        }
    }

    private var tickStep: Double { duration <= 2100 ? 300 : 600 }

    private var ticks: [Double] { Array(stride(from: tickStep, to: duration, by: tickStep)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if goldPoints.count >= 2 { goldHeader }
            ZStack(alignment: .topLeading) {
                grid
                VStack(alignment: .leading, spacing: 6) {
                    if goldPoints.count >= 2 { goldChart }
                    lane("You", entries: timeline.entries.filter { $0.isKill && $0.involvesMe }, height: 20) { _ in 0.5 }
                    lane("Kills", entries: timeline.entries.filter { $0.isKill && !$0.involvesMe }, height: 26, size: 6) { $0.byAlly == false ? 0.78 : 0.22 }
                    lane("Objectives", entries: timeline.entries.filter(\.isObjective), height: 20) { _ in 0.5 }
                    lane("Marks", entries: timeline.entries.filter { $0.kind == .bookmark }, height: 20) { _ in 0.5 }
                    axis
                }
            }
            legend
            events
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Gold

    private var goldHeader: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text("Item gold lead").font(.system(size: 12, weight: .medium))
                Spacer()
                if hasLane {
                    Picker("Gold lead", selection: $scope) {
                        ForEach(Scope.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                }
            }
            if let summary = goldSummary {
                Text(summary).font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// "Most ahead +1.8k at 14:00 · most behind −900 at 6:00"; a lead under 250 gold doesn't count as ahead or behind.
    private var goldSummary: String? {
        guard let high = goldPoints.max(by: { $0.lead < $1.lead }), let low = goldPoints.min(by: { $0.lead < $1.lead }) else { return nil }
        func signed(_ value: Double) -> String { "\(value < 0 ? "−" : "+")\(Format.compact(Int(abs(value))))" }
        var parts: [String] = []
        if high.lead >= 250 { parts.append("most ahead \(signed(high.lead)) at \(Format.clock(high.time))") }
        if low.lead <= -250 { parts.append("most behind \(signed(low.lead)) at \(Format.clock(low.time))") }
        return parts.isEmpty ? "Within 250 gold the whole game" : parts.joined(separator: " · ")
    }

    private var goldChart: some View {
        let points = goldPoints
        let limit = max(points.map { abs($0.lead) }.max() ?? 0, 500)
        return HStack(alignment: .top, spacing: spacing) {
            VStack(alignment: .trailing) {
                Text("+\(Format.compact(Int(limit)))")
                Spacer()
                Text("0")
                Spacer()
                Text("−\(Format.compact(Int(limit)))")
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(Palette.secondaryLabel)
            .frame(width: gutter, height: 84, alignment: .trailing)

            Canvas { context, size in
                let middle = size.height / 2
                func point(_ time: Double, _ lead: Double) -> CGPoint {
                    CGPoint(x: size.width * time / duration, y: middle - (size.height / 2 - 3) * lead / limit)
                }
                var line = Path()
                for (index, entry) in points.enumerated() {
                    index == 0 ? line.move(to: point(entry.time, entry.lead)) : line.addLine(to: point(entry.time, entry.lead))
                }
                var area = line
                area.addLine(to: CGPoint(x: point(points.last?.time ?? 0, 0).x, y: middle))
                area.addLine(to: CGPoint(x: point(points.first?.time ?? 0, 0).x, y: middle))
                area.closeSubpath()
                context.drawLayer { layer in
                    layer.clip(to: Path(CGRect(x: 0, y: 0, width: size.width, height: middle)))
                    layer.fill(area, with: .color(Palette.positive.opacity(0.28)))
                }
                context.drawLayer { layer in
                    layer.clip(to: Path(CGRect(x: 0, y: middle, width: size.width, height: middle)))
                    layer.fill(area, with: .color(Palette.negative.opacity(0.28)))
                }
                var zero = Path()
                zero.move(to: CGPoint(x: 0, y: middle))
                zero.addLine(to: CGPoint(x: size.width, y: middle))
                context.stroke(zero, with: .color(Palette.tertiaryLabel.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                context.stroke(line, with: .color(Palette.label), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
            .frame(height: 84)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Item gold lead over time. \(goldSummary ?? "")")
    }

    // MARK: Lanes

    /// One row of markers, left out when it has none. `y` places a marker vertically as a share of the lane's height.
    @ViewBuilder
    private func lane(_ title: String, entries: [LiveEventLog.Entry], height: CGFloat, size: CGFloat = 11,
                      y: @escaping (LiveEventLog.Entry) -> CGFloat) -> some View {
        if !entries.isEmpty { laneRow(title, entries: entries, height: height, size: size, y: y) }
    }

    private func laneRow(_ title: String, entries: [LiveEventLog.Entry], height: CGFloat, size: CGFloat,
                         y: @escaping (LiveEventLog.Entry) -> CGFloat) -> some View {
        HStack(alignment: .center, spacing: spacing) {
            Text(title).font(.system(size: 10)).foregroundStyle(Palette.secondaryLabel)
                .lineLimit(1).minimumScaleFactor(0.8).frame(width: gutter, alignment: .trailing)
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(Palette.separator).frame(height: 1).offset(y: height / 2)
                    ForEach(entries) { entry in
                        Image(systemName: entry.symbol)
                            .font(.system(size: size, weight: .bold))
                            .foregroundStyle(entry.color)
                            .position(x: proxy.size.width * entry.time / duration, y: height * y(entry))
                            .help("\(Format.clock(entry.time)) · \(entry.text)")
                    }
                }
            }
            .frame(height: height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(entries.count) events")
    }

    private var axis: some View {
        HStack(spacing: spacing) {
            Color.clear.frame(width: gutter, height: 1)
            GeometryReader { proxy in
                ForEach(ticks, id: \.self) { tick in
                    Text(Format.clock(tick))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(Palette.secondaryLabel)
                        .position(x: proxy.size.width * tick / duration, y: 7)
                }
            }
            .frame(height: 14)
        }
        .accessibilityHidden(true)
    }

    /// Faint lines at the axis ticks, across the chart and the lanes.
    private var grid: some View {
        Canvas { context, size in
            for tick in ticks {
                var line = Path()
                let x = size.width * tick / duration
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: size.height - 16))
                context.stroke(line, with: .color(Palette.separator), lineWidth: 1)
            }
        }
        .padding(.leading, gutter + spacing)
        .allowsHitTesting(false)
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                legendItem("arrowtriangle.up.fill", "your kill", Palette.positive)
                legendItem("arrowtriangle.down.fill", "your death", Palette.negative)
                legendItem("diamond.fill", "assist", Palette.secondaryLabel)
            }
            HStack(spacing: 10) {
                legendItem("flame.fill", "objective, your team", Palette.positive)
                legendItem("flame", "objective, theirs", Palette.negative)
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(Palette.secondaryLabel)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func legendItem(_ symbol: String, _ label: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 8, weight: .bold)).foregroundStyle(color)
            Text(label)
        }
    }

    // MARK: Events

    private static let listLimit = 80

    private var listed: [LiveEventLog.Entry] {
        let all = showEverything ? timeline.entries : timeline.entries.filter(\.isKeyMoment)
        return Array(all.sorted { $0.time < $1.time }.prefix(Self.listLimit))
    }

    private var events: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(showEverything ? "Every event" : "Key moments").font(.system(size: 12, weight: .medium))
                Spacer()
                Button(showEverything ? "Key moments only" : "Show every kill") { showEverything.toggle() }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
            }
            .padding(.bottom, 4)
            ForEach(listed) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Format.clock(entry.time))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Palette.secondaryLabel)
                        .frame(width: 38, alignment: .trailing)
                    Image(systemName: entry.symbol)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(entry.color)
                        .frame(width: 14)
                    Text(entry.text).font(.system(size: 12)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 20)
            }
            if listed.isEmpty {
                Text("Nothing was recorded.").font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
            }
        }
    }
}
