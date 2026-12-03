import SwiftUI

// MARK: - Objectives

/// When Dragon, Baron and any destroyed inhibitor are back: a countdown from the kills Riot announces, or
/// "Up". Names and times only. Click Dragon, Elder or Baron once it's up to mark a kill you saw that the feed
/// hasn't reported (⌃⇧D and ⌃⇧N do the same); click a marked row to take the mark back.
struct ObjectiveTimersPanel: View {
    @Environment(GameMonitor.self) private var monitor
    @Environment(OverlayManager.self) private var overlay
    @Environment(AppSettings.self) private var settings
    @Environment(\.overlayScale) private var scale

    var body: some View {
        // Move mode shows the first-spawn rows between games, so the tile has something to place.
        let live = monitor.live != nil
        if monitor.gameMode.isRift && (live || overlay.isMoveMode) {
            let allyIsBlue = monitor.activeLivePlayer?.isBlueSide ?? monitor.myTeamIsBlue
            // Redrawn every second; the entries change only when the 2 s poll sees something new.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let now = live ? monitor.estimatedGameTime(at: context.date) : 0
                let timers = ObjectiveTimers.compute(live ? LiveEventLog.shared.entries : [], now: now, mode: monitor.gameMode)
                VStack(alignment: .leading, spacing: 5 * scale) {
                    ForEach(timers) { row($0, now: now, allyIsBlue: allyIsBlue) }
                }
            }
        } else if overlay.isMoveMode {
            PanelNote(text: "Dragon, Void Grubs, Herald, Baron and inhibitor timers show here on Summoner's Rift.")
        }
    }

    @ViewBuilder private func row(_ timer: ObjectiveTimer, now: Double, allyIsBlue: Bool) -> some View {
        let look = Self.look(timer.kind, allyIsBlue: allyIsBlue)
        let content = HStack(spacing: 6 * scale) {
            Image(systemName: look.symbol).sfont(11, .semibold).foregroundStyle(look.color).frame(width: 16 * scale)
            Text(look.name).sfont(11, .medium).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            status(timer, now: now)
        }
        .frame(minHeight: 18 * scale)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)

        if let action = ObjectiveTimers.markAction(for: timer, now: now) {
            Button {
                switch action {
                case .mark(let kind): LiveEventLog.shared.mark(kind, at: monitor.estimatedGameTime())
                case .unmark(let id): LiveEventLog.shared.unmark(id)
                }
            } label: { content }
            .buttonStyle(.plain)
            .help(Self.help(timer, canMark: Self.marks(action)))
        } else {
            content.help(Self.help(timer, canMark: false))
        }
    }

    @ViewBuilder private func status(_ timer: ObjectiveTimer, now: Double) -> some View {
        let remaining = timer.readyAt - now
        HStack(spacing: 3 * scale) {
            if case .manual = timer.reason {
                Image(systemName: "pin.fill").sfont(9).foregroundStyle(Palette.secondaryLabel)
            }
            if remaining > 0 {
                Text(settings.cooldownFormat.format(remaining)).sfont(12, .semibold, rounded: true)
            } else {
                Image(systemName: "checkmark.circle.fill").sfont(10).foregroundStyle(Palette.positive)
                Text("Up").sfont(12, .semibold).foregroundStyle(Palette.positive)
            }
        }
        .frame(minWidth: 36 * scale, alignment: .trailing)
    }

    private static func marks(_ action: ObjectiveTimers.MarkAction) -> Bool {
        if case .mark = action { return true }
        return false
    }

    private static func look(_ kind: ObjectiveTimer.Kind, allyIsBlue: Bool) -> (name: String, symbol: String, color: Color) {
        switch kind {
        case .dragon: return ("Dragon", "flame.fill", Palette.caution)
        case .elder: return ("Elder Dragon", "flame.fill", Palette.tile(.objectives))
        case .baron: return ("Baron", "crown.fill", Palette.tile(.objectives))
        case .voidgrubs: return ("Void Grubs", "ladybug.fill", Palette.tile(.objectives))
        case .herald: return ("Rift Herald", "eye.fill", Palette.tile(.objectives))
        case .inhibitor(let structure, let blueSide):
            // Barracks_T1_L1: T1 is the blue side's, then the lane (L top, C mid, R bot).
            let lanes = ["L": "top", "C": "mid", "R": "bot"]
            let parts = structure.split(separator: "_")
            let lane = parts.count > 2 ? lanes[String(parts[2].prefix(1))] : nil
            let name = [blueSide == allyIsBlue ? "Your" : "Enemy", lane, "inhibitor"].compactMap { $0 }.joined(separator: " ")
            return (name, "diamond.fill", Palette.side(blue: blueSide))
        }
    }

    private static func help(_ timer: ObjectiveTimer, canMark: Bool) -> String {
        let text: String
        switch (timer.kind, timer.reason) {
        case (.voidgrubs, _): return "Void Grubs spawn once, at \(Format.clock(timer.readyAt)). This row goes when they do."
        case (.herald, _):
            return "The Rift Herald spawns once, at \(Format.clock(timer.readyAt)), and leaves at \(Format.clock(ObjectiveTimers.Times.heraldDespawn)). This row goes when it is taken."
        case (_, .firstSpawn): text = "First spawn at \(Format.clock(timer.readyAt))."
        case (_, .respawn(let killedAt, _)): text = "Killed at \(Format.clock(killedAt)); back at \(Format.clock(timer.readyAt))."
        case (_, .manual): return "Marked by you; back at \(Format.clock(timer.readyAt)). Click to remove the mark."
        }
        return canMark ? text + " Click to mark a kill you saw that the feed hasn't shown." : text
    }
}

// MARK: - ARAM Mayhem augments

/// The augments OP.GG lists for your champion in ARAM Mayhem, lowest tier number first and then by performance score.
/// A reference list: the score is OP.GG's own rating (it is never shown as a percentage of games won), and nothing here
/// reads the augment choice itself.
struct AugmentsPanel: View {
    @Environment(GameMonitor.self) private var monitor
    @Environment(MetaStore.self) private var store
    @Environment(OverlayManager.self) private var overlay
    @Environment(\.isHUD) private var isHUD
    @Environment(\.overlayScale) private var scale

    static let rows = 5

    /// The tier tracks how often an augment is taken (the lowest number is the most popular band), not how well it
    /// scores: the top scores mostly sit one tier down. It still sorts first, so the list leads with what players take.
    /// Rows without a tier or score go last, and rows whose name is blank (OP.GG has some) are dropped.
    static func ranked(_ augments: [AramAugment]) -> [AramAugment] {
        let named = augments.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return named.sorted { a, b in
            let tierA = a.tier ?? Int.max, tierB = b.tier ?? Int.max
            if tierA != tierB { return tierA < tierB }
            let scoreA = a.performance ?? -Double.infinity, scoreB = b.performance ?? -Double.infinity
            if scoreA != scoreB { return scoreA > scoreB }
            return (a.popularity ?? 0) > (b.popularity ?? 0)
        }
    }

    var body: some View {
        let champion = monitor.myChampionId
        Group {
            if monitor.gameMode.hasAugments, let champion {
                switch store.augments[champion] {
                case .loaded(let augments)?:
                    let shown = Self.ranked(augments).prefix(Self.rows)
                    if shown.isEmpty {
                        PanelNote(text: "No augment data for this champion.")
                    } else {
                        list(shown, champion: champion)
                    }
                case .failed(let message)?: PanelNote(text: message)
                case .loading?, nil: ProgressView().controlSize(.mini).tint(isHUD ? Color.white : Color.accentColor)
                }
            } else if overlay.isMoveMode {
                PanelNote(text: "ARAM Mayhem augments show here.")
            }
        }
        .task(id: champion) {
            if monitor.gameMode.hasAugments { await store.ensureAugments(champion) }
        }
    }

    private func list(_ augments: ArraySlice<AramAugment>, champion: Int) -> some View {
        VStack(alignment: .leading, spacing: 7 * scale) {
            if isHUD {
                Text("Augments for \(DataDragon.shared.champion(champion)?.name ?? "your champion")").sfont(12, .semibold)
            }
            ForEach(augments) { augment in
                VStack(alignment: .leading, spacing: 1 * scale) {
                    Text(augment.name).sfont(11, .semibold).lineLimit(1)
                    Text(caption(augment)).sfont(10).foregroundStyle(Palette.secondaryLabel).lineLimit(1)
                    if !isHUD, let desc = Self.readable(augment.desc) {
                        Text(desc).sfont(11).foregroundStyle(Palette.secondaryLabel).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .help(Self.readable(augment.desc) ?? "")
            }
            Text("Score is OP.GG's own rating.").sfont(10).foregroundStyle(Palette.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// OP.GG leaves a "?" where a number or ability name belongs ("deal ? magic damage"), so a description with one
    /// is left out rather than shown half-filled.
    static func readable(_ desc: String?) -> String? {
        guard let desc, !desc.isEmpty, !desc.contains("?") else { return nil }
        return desc
    }

    /// The tier isn't shown: it reads as a quality grade, and it is a popularity band.
    private func caption(_ augment: AramAugment) -> String {
        [augment.performance.map { "score \(Int($0.rounded()))" },
         augment.popularity.map { "\(Format.percent($0)) popular" }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - Game Plan

/// The Game Plan screen's objectives and augments sections, shown on the same terms as the overlay: objectives
/// on Summoner's Rift once the game is live, augments in ARAM Mayhem on the loading screen (if that's on)
/// or, in game, only when the Augments tile is.
struct GamePlanHUDSections: View {
    @Environment(GameMonitor.self) private var monitor
    @Environment(AppSettings.self) private var settings

    /// Which sections show, so the screen can lay out around an empty column.
    static func kinds(monitor: GameMonitor, settings: AppSettings) -> [OverlayPanelKind] {
        let mode = monitor.gameMode
        let hasLive = monitor.live != nil
        var kinds: [OverlayPanelKind] = []
        if hasLive && mode.isRift { kinds.append(.objectives) }
        if mode.hasAugments, monitor.myChampionId != nil, hasLive ? settings.isEnabled(.augments) : settings.showAugmentsOnLoading {
            kinds.append(.augments)
        }
        return kinds
    }

    var body: some View {
        ForEach(Self.kinds(monitor: monitor, settings: settings), id: \.self) { section($0) }
    }

    private func section(_ kind: OverlayPanelKind) -> some View {
        InsetSection(kind.title) {
            PanelContent(kind: kind)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Diagnostics

enum ObjectiveDiagnostics {
    /// The `objective-test` snapshot scene: the preview's timers, a few made-up games for the rules (soul, marks,
    /// inhibitors), the augment order, and the heads-up sound run against a simulated clock.
    @MainActor
    static func run() async {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        typealias Entry = LiveEventLog.Entry
        func describe(_ timers: [ObjectiveTimer]) -> String {
            timers.map { timer in
                let name: String
                switch timer.kind {
                case .dragon: name = "dragon"
                case .elder: name = "elder"
                case .baron: name = "baron"
                case .voidgrubs: name = "void grubs"
                case .herald: name = "herald"
                case .inhibitor(let structure, _): name = structure
                }
                let why: String
                switch timer.reason {
                case .firstSpawn: why = "first spawn"
                case .respawn(let killedAt, let byAlly): why = "killed \(Format.clock(killedAt))" + (byAlly.map { $0 ? " by your team" : " by theirs" } ?? "")
                case .manual(let id): why = "mark \(id)"
                }
                return "\(name) \(Format.clock(timer.readyAt)) (\(why))"
            }.joined(separator: ", ")
        }
        func readyAt(_ timers: [ObjectiveTimer], _ kind: ObjectiveTimer.Kind) -> Double? { timers.first { $0.kind == kind }?.readyAt }

        // The preview's game: Fire taken by your team at 6:12, Earth by theirs at 11:58, the clock at 14:32.
        let monitor = GameMonitor.shared
        let clock = monitor.live?.gameData?.gameTime ?? 0
        let demo = ObjectiveTimers.compute(LiveEventLog.shared.entries, now: clock, mode: monitor.gameMode)
        print("preview at \(Format.clock(clock)): \(describe(demo))")
        let dragonIn = (readyAt(demo, .dragon) ?? 0) - clock
        check("preview dragon", readyAt(demo, .dragon) == 1018 && dragonIn == 146,
              "back at \(Format.clock(readyAt(demo, .dragon) ?? 0)), \(Format.clock(dragonIn)) from now")
        check("preview baron", readyAt(demo, .baron) == 1200, "first spawn at \(Format.clock(readyAt(demo, .baron) ?? 0))")
        check("preview rows", demo.count == 3 && readyAt(demo, .herald) == 900, "\(demo.count) rows (the Herald is up at 14:32), no inhibitors")

        // The Baron pit before Baron: Void Grubs until they spawn at 8:00, then the Herald until it is taken or leaves at 19:45.
        func pit(_ entries: [Entry], at now: Double) -> [ObjectiveTimer.Kind] {
            ObjectiveTimers.compute(entries, now: now, mode: .summonersRift).map(\.kind).filter { $0 == .voidgrubs || $0 == .herald }
        }
        let heraldKill = Entry(id: 40, kind: .herald, time: 950, byAlly: true)
        let pitRows: [[ObjectiveTimer.Kind]] = [pit([], at: 0), pit([], at: 479), pit([], at: 480), pit([], at: 1184), pit([], at: 1185), pit([heraldKill], at: 1000)]
        let pitExpected: [[ObjectiveTimer.Kind]] = [[.voidgrubs], [.voidgrubs], [.herald], [.herald], [], []]
        let grubs = ObjectiveTimers.compute([], now: 0, mode: .summonersRift).first { $0.kind == .voidgrubs }
        let pitOK: Bool = pitRows == pitExpected && grubs?.readyAt == 480 && grubs.flatMap { ObjectiveTimers.markAction(for: $0, now: 500) } == nil
        check("baron pit", pitOK, "Void Grubs until 8:00, then the Herald (spawn 15:00) until 19:45 or until the feed says it was taken; neither can be marked")

        // First spawns, and no rows outside Summoner's Rift.
        let start = ObjectiveTimers.compute([], now: 0, mode: .summonersRift)
        check("first spawns", readyAt(start, .dragon) == 300 && readyAt(start, .baron) == 1200 && start.allSatisfy { $0.reason == .firstSpawn },
              describe(start))
        check("other modes", [GameMode.aram, .aramMayhem, .urf, .arena].allSatisfy { ObjectiveTimers.compute([], now: 0, mode: $0).isEmpty },
              "ARAM, ARAM Mayhem, URF and Arena have no rows; Flex has \(ObjectiveTimers.compute([], now: 0, mode: .flex).count)")

        // Soul: a team's fourth Dragon makes the next one Elder, and an Elder's successor is Elder.
        func dragon(_ id: Int, _ time: Double, ally: Bool, elder: Bool = false) -> Entry {
            Entry(id: id, kind: elder ? .elder : .dragon, time: time, byAlly: ally, dragonType: elder ? "Elder" : "Fire")
        }
        let three = (0..<3).map { dragon($0, 300 + Double($0) * 330, ally: true) }
        let afterThree = ObjectiveTimers.compute(three, now: 1000, mode: .summonersRift)
        check("three Dragons", readyAt(afterThree, .dragon) == 960 + 300, describe(afterThree.filter { $0.kind == .dragon }))
        let split = three.dropLast() + [dragon(9, 900, ally: false)]
        check("soul needs one team", ObjectiveTimers.compute(Array(split), now: 1000, mode: .summonersRift).first?.kind == .dragon,
              "two for you and one for them is still a normal Dragon")
        let soul = three + [dragon(3, 1350, ally: true)]
        let afterSoul = ObjectiveTimers.compute(soul, now: 1400, mode: .summonersRift)
        check("soul then Elder", readyAt(afterSoul, .elder) == 1350 + 360 && readyAt(afterSoul, .dragon) == nil, describe(afterSoul.filter { $0.kind == .elder }))
        let afterElder = ObjectiveTimers.compute(soul + [dragon(4, 1710, ally: false, elder: true)], now: 1800, mode: .summonersRift)
        check("Elder again", readyAt(afterElder, .elder) == 1710 + 360, describe(afterElder.filter { $0.kind == .elder }))

        // Baron, and a mark that the feed later confirms.
        let baronKill = Entry(id: 20, kind: .baron, time: 1305, byAlly: true)
        let baronMark = Entry(id: -1, kind: .baron, source: .manual, time: 1300)
        let both = ObjectiveTimers.compute([baronMark, baronKill], now: 1310, mode: .summonersRift)
        check("mark then feed", readyAt(both, .baron) == 1305 + 360 && both.first { $0.kind == .baron }?.reason == .respawn(killedAt: 1305, byAlly: true),
              "the feed's kill replaces the mark: \(describe(both.filter { $0.kind == .baron }))")
        let farMark = ObjectiveTimers.compute([baronKill, Entry(id: -2, kind: .baron, source: .manual, time: 1305 + 400)], now: 1710, mode: .summonersRift)
        check("a later mark counts", readyAt(farMark, .baron) == 1705 + 360, describe(farMark.filter { $0.kind == .baron }))

        // Marks through the log: the panel's click and ⌃⇧D.
        let log = LiveEventLog()
        let id = log.mark(.dragon, at: 400)
        let marked = ObjectiveTimers.compute(log.entries, now: 410, mode: .summonersRift)
        check("mark", readyAt(marked, .dragon) == 700 && marked.first?.reason == .manual(entryId: id), describe(marked.filter { $0.kind == .dragon }))
        log.unmark(id)
        let unmarked = ObjectiveTimers.compute(log.entries, now: 410, mode: .summonersRift)
        check("unmark", readyAt(unmarked, .dragon) == 300 && unmarked.first?.reason == .firstSpawn, describe(unmarked.filter { $0.kind == .dragon }))

        // Inhibitors: down for five minutes, gone when the feed says it's back.
        let inhibitor = Entry(id: 30, kind: .inhibitor, time: 1500, byAlly: true, structure: "Barracks_T2_C1", structureBlueSide: false)
        let key = ObjectiveTimer.Kind.inhibitor(structure: "Barracks_T2_C1", blueSide: false)
        let back = Entry(id: 31, kind: .inhibRespawned, time: 1800, structure: "Barracks_T2_C1", structureBlueSide: false)
        let down = ObjectiveTimers.compute([inhibitor], now: 1600, mode: .summonersRift)
        let late = ObjectiveTimers.compute([inhibitor], now: 1801, mode: .summonersRift)
        let announced = ObjectiveTimers.compute([inhibitor, back], now: 1799, mode: .summonersRift)
        let again = ObjectiveTimers.compute([inhibitor, back, Entry(id: 32, kind: .inhibitor, time: 2000, byAlly: false, structure: "Barracks_T2_C1", structureBlueSide: false)], now: 2010, mode: .summonersRift)
        check("inhibitor", readyAt(down, key) == 1800 && readyAt(late, key) == nil && readyAt(announced, key) == nil && readyAt(again, key) == 2300,
              "down until \(Format.clock(readyAt(down, key) ?? 0)); gone after it's back, down again until \(Format.clock(readyAt(again, key) ?? 0))")

        // A click or a hotkey marks only a row that says Up and takes back a mark of your own; inhibitors can't be marked.
        func action(_ timers: [ObjectiveTimer], _ kind: ObjectiveTimer.Kind, at now: Double) -> ObjectiveTimers.MarkAction? {
            timers.first { $0.kind == kind }.flatMap { ObjectiveTimers.markAction(for: $0, now: now) }
        }
        let actions: [ObjectiveTimers.MarkAction?] = [
            action(start, .dragon, at: 299), action(start, .dragon, at: 300), action(marked, .dragon, at: 410),
            action(afterSoul, .elder, at: 1709), action(afterSoul, .elder, at: 1710), action(down, key, at: 1900),
        ]
        let expected: [ObjectiveTimers.MarkAction?] = [nil, .mark(.dragon), .unmark(id), nil, .mark(.elder), nil]
        check("mark rule", actions == expected,
              "nothing while a row counts down, a mark once it says Up (Elder as Elder), your own mark comes back off, never an inhibitor")

        // Augments: lowest tier number first, then score; blank names (OP.GG has a "   ") are dropped.
        let json = #"{"data": {"augments": [{"id": 1, "name": "A", "tier": 4, "performance": 97.8, "popular": 0.13}, {"id": 2, "name": "B", "tier": 3, "performance": 84.8, "popular": 0.22}, {"id": 3, "name": "C", "tier": 3, "performance": 91.9, "popular": 0.2}, {"id": 4, "name": "D", "tier": 5, "performance": 93.2, "popular": 0.01}, {"id": 5, "name": "E", "tier": 4, "performance": 80.1, "popular": 0.05}, {"id": 6, "name": "   ", "tier": 3, "performance": 78.5, "popular": 0.22}, {"id": 7, "name": "", "tier": 3, "performance": 99, "popular": 0.3}]}}"#
        if let augments = try? MetaStore.parseAugments(Data(json.utf8)) {
            let order = AugmentsPanel.ranked(augments).map(\.name).joined()
            check("augment order", order == "CBAED", "tier, then score, blank names dropped (\(augments.count) parsed): \(order)")
        } else {
            check("augment order", false, "did not decode")
        }
        let withGap = "Gain ? Attack Range."
        check("augment text", AugmentsPanel.readable(withGap) == nil && AugmentsPanel.readable("Gain 20 Attack Range.") != nil && AugmentsPanel.readable(nil) == nil,
              "a description with a \"?\" placeholder is left out")

        // Enemy runes: only a different keystone than OP.GG's usual page counts (the secondary tree doesn't), and only with enough games behind it.
        func runes(keystone: Int?, secondary: Int?) -> LiveRunes? {
            let keystoneJSON = keystone.map { #""keystone": {"id": \#($0)}"# }
            let treeJSON = secondary.map { #""secondaryRuneTree": {"id": \#($0)}"# }
            let json = "{" + [keystoneJSON, treeJSON].compactMap { $0 }.joined(separator: ",") + "}"
            return try? JSONDecoder().decode(LiveRunes.self, from: Data(json.utf8))
        }
        func page(play: Int) -> OPRunePage? {
            let json = #"{"primaryPageId": 8000, "primaryRuneIds": [8010], "secondaryPageId": 8100, "play": \#(play)}"#
            return try? JSONDecoder().decode(OPRunePage.self, from: Data(json.utf8))
        }
        if let usual = page(play: 5000), let thin = page(play: 40),
           let same = runes(keystone: 8010, secondary: 8100), let otherKeystone = runes(keystone: 8230, secondary: 8100),
           let otherTree = runes(keystone: 8010, secondary: 8400), let unknown = runes(keystone: nil, secondary: nil) {
            let results = [RuneUsualness.isUnusual(same, usual: usual), RuneUsualness.isUnusual(otherKeystone, usual: usual),
                           RuneUsualness.isUnusual(otherTree, usual: usual), RuneUsualness.isUnusual(unknown, usual: usual),
                           RuneUsualness.isUnusual(otherKeystone, usual: thin), RuneUsualness.isUnusual(otherKeystone, usual: nil)]
            check("enemy runes", results == [false, true, false, false, false, false],
                  "usual page false, other keystone true, other tree false, nothing reported false, thin sample false, no page false: \(results)")
        } else {
            check("enemy runes", false, "did not decode")
        }
        // The preview's Garen takes Phase Rush; whether that is flagged depends on OP.GG's live page for him.
        if let garen = monitor.live?.allPlayers.first(where: { $0.championName == "Garen" }), let garenRunes = garen.runes {
            let usual = MetaStore.shared.champion(DataDragon.shared.championKey(live: garen), MetaPosition(clientPosition: garen.position), monitor.gameMode)?.value?.runes
            let keystone = usual?.keystone.map { DataDragon.shared.runeName($0) } ?? "not loaded"
            print("info preview Garen: \(garenRunes.keystone?.displayName ?? "?"); OP.GG's usual keystone: \(keystone); flagged: \(RuneUsualness.isUnusual(garenRunes, usual: usual))")
        }

        // The sound: a clock run through the preview's timers, 1 s at a time, with a 30 s lead.
        let alerts = ObjectiveAlerts()
        var played: [(Int, String)] = []
        var second = Int(clock)
        alerts.playSound = { played.append((second, "")) }
        for tick in Int(clock)...(Int(clock) + 600) {
            second = tick
            alerts.check(ObjectiveTimers.compute(LiveEventLog.shared.entries, now: Double(tick), mode: .summonersRift), now: Double(tick), lead: 30)
        }
        let times = played.map { Format.clock(Double($0.0)) }
        check("sound once", played.map { $0.0 } == [872, 988, 1170], "30 s lead over 10 minutes of preview clock: \(played.count) sounds, at \(times.joined(separator: ", ")) (the Herald at 15:00, Dragon back at 16:58, Baron at 20:00)")
        alerts.reset()
        let afterReset = alerts.check(demo, now: 990, lead: 30)
        check("sound reset", afterReset == 1, "\(afterReset) sound for the same Dragon after a reset (a new game)")
        let sooner = ObjectiveAlerts()
        sooner.playSound = {}
        let early = sooner.check(demo, now: 900, lead: 30)
        let sameTimer = sooner.check(demo, now: 900, lead: 60) + sooner.check(demo, now: 960, lead: 60)
        check("sound lead", early == 0 && sameTimer == 1, "nothing 118 s out with a 30 s lead; one sound once it is inside a 60 s lead, none again")
        let fresh = ObjectiveAlerts()
        fresh.playSound = {}
        let none = fresh.check(demo, now: 1018, lead: 30)
        check("no sound once up", none == 0, "\(none) sounds when the Dragon is already up")
    }
}
