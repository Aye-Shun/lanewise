import AppKit
import SwiftUI

extension SnapshotHooks {
    /// History track: games, grades, timelines and OP.GG lookups.
    ///
    /// Besides warming data for the scenes the runner knows (`history`, `history-detail`, `lookup`, `lookup-opgg`, `progress`),
    /// this answers four scenes of its own, which render or print and then end the process:
    /// `grade-test` (the sample games' grades), `history-timeline` (the timeline at the inspector's width and the card's) and
    /// `lookup-states` (searching, no player found and can't look up). `lookup-test` is the OP.GG check, and it contacts OP.GG
    /// only with `--live`: a real lookup of a public pro (`--riot-id "Hide on bush#KR1" --region KR`), an unknown ID, and
    /// what the screen says offline, then the Player Lookup screen as it ended up goes to the `--snapshot` file. Run it with
    /// the network on, and again inside `sandbox-exec` with the network denied to see the offline state. Without `--live`
    /// it only checks the messages.
    static func prepareHistory(_ scene: String) async {
        switch scene {
        case "history", "history-detail", "progress":
            // The newest sample game's champion data, for the rank average in its grade.
            guard let game = DemoData.history().first else { return }
            let mode = GameMode(mapId: game.mapId, queueId: game.queueId)
            await MetaStore.shared.ensureChampion(game.me.championId, MetaPosition(clientPosition: game.me.position), mode)
            if scene == "progress" { await MatchHistoryStore.shared.reload() }
        case "grade-test":
            gradeTest()
            finish()
        case "history-timeline":
            await renderTimeline()
            finish()
        case "lookup-states":
            await renderLookupStates()
            finish()
        case "lookup-test":
            await LookupDiagnostics.run(live: isLive)
            if isLive { await renderLookupResult() }
            finish()
        default:
            break
        }
    }

    // MARK: - Helpers

    /// `--live`: the scene may ask OP.GG about a real player. Without it nothing here goes over the network.
    static var isLive: Bool { CommandLine.arguments.contains("--live") }

    private static func finish() -> Never {
        fflush(stdout)
        exit(0)
    }

    private static func argument(_ name: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// Draws a view to the `--snapshot` file, `width` wide and as tall as it needs.
    @MainActor
    private static func render<Content: View>(_ content: Content, width: CGFloat) async {
        guard let output = argument("--snapshot") else { return }
        let view = content.frame(width: width).fixedSize(horizontal: false, vertical: true)
        let host = NSHostingView(rootView: AnyView(view.withAppEnvironment()))
        host.frame = CGRect(origin: .zero, size: CGSize(width: width, height: host.fittingSize.height))
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: argument("--appearance") == "light" ? .aqua : .darkAqua)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(1.5))
        host.frame = CGRect(origin: .zero, size: CGSize(width: width, height: host.fittingSize.height))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: output))
        }
        window.orderOut(nil)
    }

    // MARK: - Scenes

    /// The timeline of the newest sample game as it looks in the inspector (300 pt) and on the post-game card (740 pt).
    @MainActor
    private static func renderTimeline() async {
        guard let game = DemoData.history().first, let timeline = DemoData.timeline(for: game) else { return }
        let row = HStack(alignment: .top, spacing: 24) {
            InsetSection("Timeline", trailing: Format.clock(timeline.duration)) { TimelineBody(timeline: timeline) }
                .frame(width: 300)
            InsetSection("Timeline", trailing: Format.clock(timeline.duration)) { TimelineBody(timeline: timeline) }
        }
        .padding(20)
        .background(Palette.canvas)
        await render(row, width: 1100)
    }

    /// What Player Lookup says before a search, while searching, for an unknown ID and when OP.GG can't be reached.
    @MainActor
    private static func renderLookupStates() async {
        func panel(_ title: String, _ state: PlayerLookupStore.State) -> some View {
            let store = PlayerLookupStore()
            store.forceOPGG = true
            if case .idle = state {} else { store.query = "Hide on bush#KR1" }
            store.showForPreview(state, source: .opgg(region: AppSettings.shared.effectiveLookupRegion))
            return VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.secondaryLabel)
                PlayerLookupView()
                    .environment(store)
                    .frame(height: 330)
                    .background(Palette.canvas)
            }
        }
        let row = HStack(alignment: .top, spacing: 16) {
            panel("Before searching", .idle)
            panel("Searching", .searching("Hide on bush#KR1"))
            panel("Unknown ID", .notFound("zzqxnotarealplayer9981#ZZQ9"))
            panel("No network", PlayerLookupStore.failureState(URLError(.notConnectedToInternet), riotID: "Hide on bush#KR1"))
        }
        .padding(16)
        .background(Palette.group)
        await render(row, width: 1900)
    }

    /// The screen after the real lookup of `lookup-test` (the profile and games it found, or the message it ended on),
    /// written to the `--snapshot` file.
    @MainActor
    private static func renderLookupResult() async {
        let lookup = PlayerLookupStore.shared
        lookup.forceOPGG = true
        let navigation = Navigation.shared
        navigation.selection = .lookup
        if let store = lookup.history, let first = store.games.first {
            navigation.selectedGame = first.gameId
            navigation.showInspector = true
            await store.loadDetail(first.gameId)
            let dragon = DataDragon.shared
            let players = store.details[first.gameId]?.value?.players ?? []
            var urls: [URL] = store.games.flatMap(\.me.items).compactMap { dragon.itemIcon($0) }
            urls += store.games.compactMap { dragon.championIcon($0.me.championId) }
            urls += players.compactMap { dragon.championIcon($0.championId) }
            if let icon = dragon.profileIcon(lookup.foundProfile?.summoner?.profileIconId) { urls.append(icon) }
            await withTaskGroup(of: Void.self) { group in
                for url in Set(urls) { group.addTask { _ = await ImageCache.shared.image(for: url) } }
            }
        }
        await render(RootView().frame(height: 1000), width: 1280)
    }

    /// The sample games' grades, one line each, to see the scales against numbers that look plausible.
    @MainActor
    private static func gradeTest() {
        let games = DemoData.history()
        for game in games {
            let me = game.me
            let role = GameGrade.role(of: game)
            let detail = DemoData.gameDetail(for: game)
            let line = "\(DataDragon.shared.champion(me.championId)?.name ?? "?") \(role) \(game.queueName) \(Format.clock(Double(game.durationSeconds))) \(me.kills)/\(me.deaths)/\(me.assists) \(me.cs)cs \(me.vision)v \(me.damage / max(game.durationSeconds / 60, 1))dpm"
            guard let grade = GameGrade(game: game, detail: detail, recent: games, rankMeta: nil) else {
                print("\(line): not graded\(game.isRemake ? " (remake)" : "")")
                continue
            }
            let facets = grade.facets.map { "\($0.name.prefix(3)) \($0.letter.label)" }.joined(separator: " ")
            print("\(line): \(grade.overall.label) \"\(grade.title)\" [\(facets)] \(grade.titleDetail)")
        }
        // What a saved timeline weighs: a sample game's, and the most the log keeps (400 entries, a gold sample a minute for 90 minutes).
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let first = games.first, let timeline = DemoData.timeline(for: first), let data = try? encoder.encode(timeline) {
            print("timeline file of the newest sample game: \(data.count / 1000) KB (\(timeline.entries.count) entries, \(timeline.goldSamples.count) gold samples)")
            var worst = timeline
            worst.entries = (0..<400).map { index in
                LiveEventLog.Entry(id: index, kind: .championKill, time: Double(index * 4), byAlly: index.isMultiple(of: 2),
                                   killerChampion: 103, victimChampion: 157, assisterChampions: [64, 12, 22], involvesMe: true,
                                   isMyKill: true, isMyDeath: false, structure: nil, structureBlueSide: nil, dragonType: nil, stolen: false,
                                   goldLead: 1200, teamGoldLead: 3400)
            }
            worst.goldSamples = (0...90).map { LiveEventLog.GoldSample(time: Double($0 * 60), lead: 1200, teamLead: 3400) }
            if let data = try? encoder.encode(worst) { print("largest timeline file (400 entries, 91 gold samples): \(data.count / 1000) KB") }
        }
        let averages = GameGrade.averages(of: games, details: [:])
        print("radar over \(games.count) games: " + averages.map { "\($0.kind.name) \($0.letter.label) (\(String(format: "%.2f", $0.score)), \($0.games) games)" }.joined(separator: ", "))
    }
}

/// The OP.GG lookup check. Prints one line per check (`ok` or `FAIL`).
@MainActor
private enum LookupDiagnostics {
    static func run(live: Bool) async {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        func argument(_ name: String) -> String? {
            let arguments = CommandLine.arguments
            return arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }

        let riotID = argument("--riot-id") ?? "Hide on bush#KR1"
        let region = argument("--region") ?? "KR"
        guard let hash = riotID.lastIndex(of: "#") else { return print("FAIL riot id: needs Name#TAG") }
        let name = String(riotID[..<hash])
        let tag = String(riotID[riotID.index(after: hash)...])
        let unknownID = "zzqxnotarealplayer9981#ZZQ9"
        print(live ? "OP.GG lookup check: \(riotID) in \(region)" : "OP.GG lookup check without --live: nothing is sent to OP.GG")

        // The lookup writes nothing to the disk cache and no recent search.
        let cacheFiles = { lookupFileCount(naming: name) }
        let filesBefore = cacheFiles()
        let recentBefore = UserDefaults.standard.stringArray(forKey: "recentLookups") ?? []
        let regionBefore = AppSettings.shared.lookupRegion

        // The id map: a stable, positive Int per opaque OP.GG id.
        let sample = "m_eaDVNbCj-PJl0HG2MskNDjLMeO0tzpeHjxSn4RXwE="
        check("game id map", OPGGLookup.stableID(sample) == OPGGLookup.stableID(sample) && OPGGLookup.stableID(sample) > 0
                && OPGGLookup.stableID(sample) != OPGGLookup.stableID(sample + "x"),
              "\(OPGGLookup.stableID(sample)) for the same id each time, positive, and different for another id")

        // The sentences for failures.
        let offlineState = PlayerLookupStore.failureState(URLError(.notConnectedToInternet), riotID: riotID)
        if case .failed(let message) = offlineState {
            check("offline message", message.hasPrefix("Can't reach OP.GG"), "\"\(message)\"")
        } else {
            check("offline message", false, "not a failed state")
        }
        if case .notFound = PlayerLookupStore.failureState(OPGGClient.OPGGError.notFound("Summoner not found"), riotID: unknownID) {
            check("unknown ID message", true, "-32600 \"Summoner not found\" reads as No Player Found")
        } else {
            check("unknown ID message", false, "not a notFound state")
        }

        // Everything below asks OP.GG about a player, so it needs `--live`.
        guard live else { return print("skip lookup: add --live to look up \(riotID) in \(region) on OP.GG, which sends them to OP.GG") }

        // A real lookup, end to end through the lookup store.
        let store = PlayerLookupStore.shared
        let found = await store.lookupOPGG(riotID: riotID, name: name, tag: tag, region: region)
        switch store.state {
        case .found(let profile):
            check("profile", found != nil && profile.riotID == riotID || profile.riotID?.caseInsensitiveCompare(riotID) == .orderedSame,
                  "\(profile.riotID ?? "-"), level \(profile.level ?? 0), \(profile.summoner?.profileIconId.map { "icon \($0)" } ?? "no icon"), solo \(profile.solo.map { "\($0.title) \($0.leaguePoints) LP \($0.wins)W \($0.losses)L" } ?? "unranked"), flex \(profile.flex.map(\.title) ?? "unranked"), pro \(store.proName ?? "none")")
            guard let history = store.history else { return check("games", false, "no history store") }
            check("games", !history.games.isEmpty && history.games.count <= 20 && history.reachedEnd,
                  "\(history.games.count) games, one page (reachedEnd \(history.reachedEnd)), error \(history.error ?? "none")")
            if let game = history.games.first {
                let me = game.me
                check("newest game", me.items.count == 7 && me.championId > 0 && game.durationSeconds > 0,
                      "\(DataDragon.shared.champion(me.championId)?.name ?? "champion \(me.championId)") \(me.position ?? "no position") \(game.queueName) \(me.win ? "win" : "loss") \(me.kills)/\(me.deaths)/\(me.assists) \(me.cs) CS \(Format.clock(Double(game.durationSeconds))) \(game.createdAt.formatted(date: .abbreviated, time: .shortened)), \(me.items.count) item slots, keystone \(me.keystone.map(String.init) ?? "-"), spells \(me.spells)")
                await history.loadDetail(game.gameId)
                if case .loaded(let detail)? = history.details[game.gameId] {
                    let mine = detail.players.filter { $0.puuid == me.puuid }.count
                    check("game detail", detail.players.count == 10 && detail.blue.count == 5 && detail.red.count == 5 && mine == 1,
                          "\(detail.players.count) players (\(detail.blue.count) blue, \(detail.red.count) red), the searched player once, names such as \(detail.players.prefix(3).compactMap(\.name).joined(separator: ", "))")
                    if let grade = GameGrade(game: game, detail: detail, recent: history.games, rankMeta: nil, hasVision: history.hasVisionScore) {
                        check("grade from OP.GG data", true, "\(grade.overall.label) \"\(grade.title)\" [\(grade.facets.map { "\($0.name) \($0.letter.label)" }.joined(separator: ", "))]")
                    } else {
                        check("grade from OP.GG data", true, "not graded (\(game.queueName), \(Format.clock(Double(game.durationSeconds))))")
                    }
                } else {
                    check("game detail", false, "\(String(describing: history.details[game.gameId]))")
                }
            }
        case .failed(let message):
            // No route to OP.GG: this is the state the screen shows.
            check("offline", message.hasPrefix("Can't reach OP.GG"), "the real lookup failed and the screen says \"\(message)\"")
        case .notFound:
            check("profile", false, "OP.GG says \(riotID) isn't in \(region)")
        default:
            check("profile", false, "state \(store.state)")
        }

        // An unknown ID.
        let other = PlayerLookupStore()
        _ = await other.lookupOPGG(riotID: unknownID, name: "zzqxnotarealplayer9981", tag: "ZZQ9", region: region)
        switch other.state {
        case .notFound(let id): check("unknown ID", true, "\(id) → No Player Found")
        case .failed(let message): check("unknown ID", message.hasPrefix("Can't reach OP.GG"), "offline: \"\(message)\"")
        default: check("unknown ID", false, "state \(other.state)")
        }

        check("nothing written", cacheFiles() == filesBefore && (UserDefaults.standard.stringArray(forKey: "recentLookups") ?? []) == recentBefore
                && AppSettings.shared.lookupRegion == regionBefore,
              "cache files naming the player \(filesBefore) → \(cacheFiles()), recent searches and the lookup region unchanged")
    }

    /// Files in the OP.GG disk cache that name the looked-up player. Other files there (builds, matchups, the pro builds another
    /// build may be fetching) aren't what is being checked.
    private static func lookupFileCount(naming gameName: String) -> Int {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return 0 }
        let directory = base.appendingPathComponent("Lanewise/opgg")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { name in
            guard name.hasSuffix(".json"), let text = try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8) else { return false }
            return text.contains("\"game_name\":\"\(gameName)\"")
        }.count
    }
}
