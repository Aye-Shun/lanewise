import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Renders screens with demo data to PNG files without showing any window, for checking the
/// UI without a running game: `Lanewise --snapshot out.png --scene draft`.
///
/// Scenes: overview, history, history-detail, history-timeline, lookup, lookup-opgg, lookup-lobby, lookup-states,
/// pool, progress, champions, champions-search, champions-aram, tft, draft, draft-noslot, pickboard, situational, probuilds, players, players-inspector, plan,
/// plan-loading, scoreboard, settings, settings-general, overlays, overlays-aram, loading, loading-aram, menubar, tilt.
/// Diagnostics (they print instead of rendering): timer-test, tab-stress, window-sizing, objective-test,
/// decode-test, opgg-test, mode-test, session-test, grade-test, discord-test, update-test (and update-install-test,
/// which `scripts/ci-checks.sh` runs on throwaway bundles), and lookup-test, which asks OP.GG about `--riot-id` only
/// with `--live`.
/// Add `--appearance light` to render the light appearance, and `--sort meta|matchup|teamFit|mine` to
/// pick the pick board's order in `pickboard`. Scenes never write settings.
@MainActor
enum SnapshotRunner {
    private static var delegate: Delegate?

    static func run(output: String, arguments: [String]) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let delegate = Delegate(output: output, arguments: arguments)
        self.delegate = delegate
        app.delegate = delegate
        app.run()
    }

    final class Delegate: NSObject, NSApplicationDelegate {
        let output: String
        let scene: String
        let appearance: String
        let sort: String?
        private var window: NSWindow?

        init(output: String, arguments: [String]) {
            self.output = output
            if let index = arguments.firstIndex(of: "--scene"), index + 1 < arguments.count {
                scene = arguments[index + 1]
            } else {
                scene = "players"
            }
            if let index = arguments.firstIndex(of: "--appearance"), index + 1 < arguments.count {
                appearance = arguments[index + 1]
            } else {
                appearance = "dark"
            }
            if let index = arguments.firstIndex(of: "--sort"), index + 1 < arguments.count {
                sort = arguments[index + 1]
            } else {
                sort = nil
            }
        }

        func applicationDidFinishLaunching(_ notification: Notification) {
            Task { @MainActor in
                await render()
                NSApp.terminate(nil)
            }
        }

        @MainActor
        private func render() async {
            if scene == "mode-test" {
                Self.modeTest()
                return
            }
            // The updater's checks need no static data and no preview.
            if scene == "update-test" {
                await UpdateDiagnostics.run()
                return
            }
            if scene == "update-install-test" {
                await UpdateDiagnostics.installTest(arguments: CommandLine.arguments)
                return
            }
            await DataDragon.shared.load()
            let monitor = GameMonitor.shared
            SnapshotHooks.pickBoardSort = sort.flatMap(PickBoardSort.init(rawValue:))
            monitor.enterDemo(Self.stage(scene), mode: Self.mode(scene))
            if scene == "decode-test" {
                await Self.staticDataTest()
                Self.decodeTest()
                return
            }
            if scene == "session-test" {
                Self.sessionTest()
                return
            }
            if scene == "opgg-test" {
                await Self.opggTest()
                return
            }
            if scene == "discord-test" {
                await DiscordDiagnostics.run()
                return
            }
            if scene == "lookup-test" && !SnapshotHooks.isLive {
                // Nothing may ask OP.GG without --live, so the build data other scenes warm is skipped too.
                await SnapshotHooks.prepareHistory(scene)
                return
            }

            let enemies = Role.sorted((monitor.live?.allPlayers ?? []).filter { !$0.isBlueSide })
            if scene == "timer-test" {
                // Diagnostic: click an enemy's Flash, then watch it count down on the real clock.
                guard let enemy = enemies.first,
                      let spell = DataDragon.shared.spell(live: enemy.summonerSpells?.summonerSpellOne) else {
                    print("no enemy spell")
                    return
                }
                CooldownTracker.shared.toggle(player: enemy, slot: 0, spell: spell, now: monitor.estimatedGameTime())
                for second in 0...4 {
                    let left = CooldownTracker.shared.remaining(player: enemy, slot: 0, now: monitor.estimatedGameTime()) ?? -1
                    print(String(format: "t+%ds  %@ remaining %.1f s", second, spell.name, left))
                    try? await Task.sleep(for: .seconds(1))
                }
                return
            }
            if scene == "overlays" || scene == "plan" || scene == "overlays-item" {
                // Show a couple of spells mid-cooldown in the render (Game Plan then has its Copy Timers button).
                let now = monitor.estimatedGameTime()
                for (index, slot) in [(1, 0), (3, 1)] where index < enemies.count {
                    let enemy = enemies[index]
                    if let spell = DataDragon.shared.spell(live: enemy.summonerSpells?.both[slot] ?? nil) {
                        CooldownTracker.shared.toggle(player: enemy, slot: slot, spell: spell, now: now - 70)
                    }
                }
            }

            // Warm meta data and images so the snapshot shows real content.
            let store = MetaStore.shared
            await store.ensureLaneMeta()
            await store.ensureChampion(monitor.myChampionId, monitor.myPosition, monitor.gameMode)
            // Everyone else's, and the common page the top players' runes are compared with, are the default sample.
            await store.ensureChampion(monitor.myChampionId, monitor.myPosition, monitor.gameMode, sample: .other)
            for key in monitor.allyChampions + monitor.enemyChampions where key != monitor.myChampionId {
                await store.ensureChampion(key, nil, monitor.gameMode, sample: .other)
            }
            // The demo lane is Ahri against Yasuo in mid; ARAM Mayhem has augments instead.
            let laneOpponent = monitor.laneOpponentChampion ?? DataDragon.shared.champion(named: "Yasuo")?.key
            await store.ensureMatchup(monitor.myChampionId, laneOpponent, monitor.myPosition ?? .mid)
            if monitor.gameMode.hasAugments { await store.ensureAugments(monitor.myChampionId) }
            var urls = DemoData.imageURLs()
            // Runes on the Lanes tile (every player's keystone and trees) and in the matchup card.
            let liveRunes = (monitor.live?.allPlayers ?? []).compactMap(\.runes)
            urls += liveRunes.flatMap { [$0.keystone?.id, $0.primaryRuneTree?.id, $0.secondaryRuneTree?.id] }
                .compactMap { $0 }.compactMap { DataDragon.shared.runeIcon($0) }
            if let matchup = store.matchup(monitor.myChampionId, laneOpponent, monitor.myPosition ?? .mid)?.value {
                urls += (matchup.runes?.allPerkIDs ?? []).compactMap { DataDragon.shared.runeIcon($0) }
                urls += [matchup.runes?.primaryPageId, matchup.runes?.secondaryPageId].compactMap { $0 }.compactMap { DataDragon.shared.runeIcon($0) }
                urls += ([matchup.starter, matchup.boots].compactMap { $0 } + matchup.core).flatMap(\.items).compactMap { DataDragon.shared.itemIcon($0) }
            }
            if let meta = store.champion(monitor.myChampionId, monitor.myPosition, monitor.gameMode)?.value {
                let items = [meta.starter, meta.core, meta.boots].compactMap { $0?.items }.flatMap { $0 }
                    + (meta.fourth + meta.fifth + meta.sixth).flatMap(\.items)
                urls += items.compactMap { DataDragon.shared.itemIcon($0) }
                urls += (meta.runes?.allPerkIDs ?? []).compactMap { DataDragon.shared.runeIcon($0) }
                urls += [meta.runes?.primaryPageId, meta.runes?.secondaryPageId].compactMap { $0 }.compactMap { DataDragon.shared.runeIcon($0) }
                urls += meta.hardestMatchups.compactMap { DataDragon.shared.championIcon($0.championId) }
                urls += (meta.synergies?.support ?? []).compactMap { DataDragon.shared.championIcon($0.synergyChampionId) }
            }
            if scene == "overlays-item" {
                // The note the HUD's header shows when the lane opponent finishes an item (Infinity Edge here).
                ItemAlerts.shared.showForPreview(champion: laneOpponent, item: 3031)
                urls += [DataDragon.shared.itemIcon(3031)].compactMap { $0 }
            }
            OverlayManager.shared.updateVisibility()
            await withTaskGroup(of: Void.self) { group in
                for url in Set(urls) { group.addTask { _ = await ImageCache.shared.image(for: url) } }
            }

            await SnapshotHooks.prepareLanes(scene)
            await SnapshotHooks.prepareHUD(scene)
            await SnapshotHooks.prepareHistory(scene)
            await SnapshotHooks.prepareProgress(scene)
            await SnapshotHooks.prepareMenuBar(scene)
            await SnapshotHooks.prepareChampions(scene)

            if scene == "objective-test" {
                await ObjectiveDiagnostics.run()
                return
            }
            if scene == "tab-stress" {
                // Diagnostic: flip "Tab held" rapidly on a real, offscreen HUD window and check the
                // window always ends up the size of its content.
                OverlayManager.shared.debugTabOverride = false
                OverlayManager.shared.updateVisibility()
                let window = OverlayWindow(content: OverlayHost(window: .hud))
                window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
                window.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(1.5))
                let settled = window.frame.size
                var resizes = 0
                var rng = SeededGenerator(seed: 99)
                var mismatches = 0
                for round in 1...60 {
                    OverlayManager.shared.debugTabOverride = Bool.random(using: &rng)
                    OverlayManager.shared.updateVisibility()
                    try? await Task.sleep(for: .milliseconds(Int.random(in: 5...120, using: &rng)))
                    if window.frame.size != settled { resizes += 1 }
                    if round % 3 == 0 {
                        try? await Task.sleep(for: .milliseconds(400))
                        let measure = NSHostingView(rootView: OverlayHost(window: .hud).fixedSize())
                        let expected = measure.fittingSize
                        let actual = window.frame.size
                        if abs(expected.width - actual.width) > 1 || abs(expected.height - actual.height) > 1 {
                            mismatches += 1
                            print("round \(round): tab=\(OverlayManager.shared.debugTabOverride ?? false) window \(Int(actual.width))x\(Int(actual.height)) but content \(Int(expected.width))x\(Int(expected.height))")
                        }
                    }
                }
                print("checks done, mismatches: \(mismatches), HUD resized on Tab: \(resizes) times (size \(Int(settled.width))x\(Int(settled.height)))")
                window.close()
                return
            }
            if scene == "window-sizing" {
                // Diagnostic: real overlay windows, kept offscreen, should size to their content.
                var windows: [OverlayWindow] = []
                for kind in OverlayWindowKind.allCases {
                    let window = OverlayWindow(content: OverlayHost(window: kind))
                    window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
                    window.orderFrontRegardless()
                    windows.append(window)
                }
                try? await Task.sleep(for: .seconds(2))
                for (kind, window) in zip(OverlayWindowKind.allCases, windows) {
                    print("\(kind.title): \(Int(window.frame.width))x\(Int(window.frame.height))")
                    window.close()
                }
                return
            }

            let view: AnyView
            var size = CGSize(width: 1280, height: 860)
            var natural = false
            let navigation = Navigation.shared
            switch scene {
            case "overview": navigation.selection = .overview
            case "lookup", "lookup-opgg":
                navigation.selection = .lookup
                PlayerLookupStore.shared.forceOPGG = scene == "lookup-opgg"
                await PlayerLookupStore.shared.search("Windwall#YAS")
                if let store = PlayerLookupStore.shared.history {
                    var urls: [URL] = store.games.flatMap(\.me.items).compactMap { DataDragon.shared.itemIcon($0) }
                    urls += store.games.compactMap { DataDragon.shared.championIcon($0.me.championId) }
                    if let icon = DataDragon.shared.profileIcon(PlayerLookupStore.shared.foundProfile?.summoner?.profileIconId) { urls.append(icon) }
                    await withTaskGroup(of: Void.self) { group in
                        for url in Set(urls) { group.addTask { _ = await ImageCache.shared.image(for: url) } }
                    }
                    if let first = store.games.first {
                        navigation.selectedGame = first.gameId
                        await store.loadDetail(first.gameId)
                    }
                }
                size.height = 1000
            case "history", "history-detail":
                navigation.selection = .history
                await MatchHistoryStore.shared.reload()
                if let first = MatchHistoryStore.shared.games.first {
                    navigation.selectedGame = first.gameId
                    await MatchHistoryStore.shared.loadDetail(first.gameId)
                    let games = MatchHistoryStore.shared.games
                    let players = MatchHistoryStore.shared.details[first.gameId]?.value?.players ?? []
                    var urls: [URL] = games.flatMap(\.me.items).compactMap { DataDragon.shared.itemIcon($0) }
                    urls += games.compactMap { DataDragon.shared.championIcon($0.me.championId) }
                    urls += players.compactMap { DataDragon.shared.championIcon($0.championId) }
                    await withTaskGroup(of: Void.self) { group in
                        for url in Set(urls) { group.addTask { _ = await ImageCache.shared.image(for: url) } }
                    }
                }
                size.height = scene == "history" ? 1000 : 1500
            case "champselect", "draft", "draft-noslot":
                navigation.selection = .draft
                // What Draft says when League's rune pages are full.
                monitor.previewRunePageSlotMissing(scene == "draft-noslot")
                // The runes sit under the pick board, so the warning needs the taller render.
                size.height = scene == "draft-noslot" ? 1900 : 1200
            case "situational":
                navigation.selection = .draft
                size.height = 2600
            case "pickboard":
                navigation.selection = .draft
                size.height = 2200
            case "plan", "plan-loading":
                navigation.selection = .plan
                size.height = 1000
            case "pool": navigation.selection = .pool
            case "champions", "champions-search", "champions-aram":
                navigation.selection = .champions
                // The ranked page is the long one: it ends with who the champion beats and its partners.
                size.height = scene == "champions" ? 1700 : 1240
            case "tft", "tft-search", "tft-units", "tft-items":
                navigation.selection = .tft
                let tft = TFTStore.shared
                await tft.ensure()
                var tftURLs: [URL?] = []
                // The other lists open on the unit the first comp is built around, and on its first item.
                let carry: TFTUnit? = tft.decks?.value?.first?.final.unitsByImportance.first
                if scene == "tft-search", let carry {
                    navigation.tftQuery = tft.statics.championName(carry.key)
                } else if scene == "tft-units" {
                    navigation.tftTab = .units
                    tftURLs += tft.statics.units.map { tft.statics.championIcon($0.id) }
                    if let carry {
                        navigation.selectedTFTUnit = carry.key
                        await tft.ensureBuilds(unit: carry.key)
                        let builds = tft.unitBuilds[carry.key]?.value
                        for build in builds?.builds ?? [] { tftURLs += build.items.map { tft.statics.itemIcon($0) } }
                        tftURLs += (builds?.items ?? []).map { tft.statics.itemIcon($0.item) }
                    }
                } else if scene == "tft-items" {
                    navigation.tftTab = .items
                    tftURLs += (tft.recipes?.value?.catalog ?? []).map { tft.statics.itemIcon($0.id) }
                    if let item = carry?.items.first {
                        navigation.selectedTFTItem = item
                        await tft.ensureHolders(item: item)
                        tftURLs += (tft.itemHolders[item]?.value ?? []).map { tft.statics.championIcon($0.unit) }
                    }
                }
                for deck in tft.decks?.value ?? [] {
                    for unit in deck.final.units {
                        tftURLs.append(tft.statics.championIcon(unit.key))
                        tftURLs += unit.items.map { tft.statics.itemIcon($0) }
                    }
                    tftURLs += deck.final.traits.map { tft.statics.traitIcon($0.key) }
                }
                if let recipes = tft.recipes?.value {
                    for first in recipes.components {
                        tftURLs.append(tft.statics.itemIcon(first))
                        for second in recipes.components {
                            if let item = recipes.item(first, second) { tftURLs.append(tft.statics.itemIcon(item)) }
                        }
                    }
                }
                let tftWarm = Set(tftURLs.compactMap { $0 })
                await withTaskGroup(of: Void.self) { group in
                    for url in tftWarm { group.addTask { _ = await ImageCache.shared.image(for: url) } }
                }
                size.height = scene == "tft-units" || scene == "tft-items" ? 1500 : 1620
            case "lookup-lobby":
                // The champ select chat, pasted: the sample team of five, and one Riot ID nobody has.
                navigation.selection = .lookup
                let chat = ["Noxian Axe #TOP1", "Insec Pending #LEE", "Moonlit Fox #NA1", "Get Excited #BOOM", "Lantern Please #HOOK", "Nobody Home #NOPE"]
                    .map { "\($0) joined the lobby" }.joined(separator: "\n")
                let lookup = PlayerLookupStore.shared
                await lookup.searchLobby(LobbyPaste.riotIDs(from: chat))
                // A pin, which a preview keeps in memory only.
                if !lookup.isFavorite("Windwall#YAS") { lookup.toggleFavorite("Windwall#YAS") }
                await lookup.search("Moonlit Fox#NA1")
                lookup.query = chat
                var lobbyURLs: [URL?] = []
                for entry in lookup.lobby {
                    guard case .found(let profile) = entry.status else { continue }
                    lobbyURLs.append(DataDragon.shared.profileIcon(profile.summoner?.profileIconId))
                    let pool = PlayerInsight(profile: profile, championId: nil, mapId: nil).championPool
                    lobbyURLs += pool.map { DataDragon.shared.championIcon($0.champion) }
                }
                if let store = lookup.history {
                    lobbyURLs += store.games.flatMap(\.me.items).map { DataDragon.shared.itemIcon($0) }
                    lobbyURLs += store.games.map { DataDragon.shared.championIcon($0.me.championId) }
                    if let first = store.games.first {
                        navigation.selectedGame = first.gameId
                        await store.loadDetail(first.gameId)
                    }
                }
                let lobbyWarm = Set(lobbyURLs.compactMap { $0 })
                await withTaskGroup(of: Void.self) { group in
                    for url in lobbyWarm { group.addTask { _ = await ImageCache.shared.image(for: url) } }
                }
                size.height = 1100
            case "progress":
                navigation.selection = .progress
                size = CGSize(width: 1100, height: 1760)
            case "scoreboard": navigation.selection = .scoreboard
            case "players-inspector":
                navigation.selection = .players
                navigation.selectedPlayer = "demo-7"
                size.height = 1000
            default:
                navigation.selection = .players
                navigation.showInspector = false
            }
            switch scene {
            case "settings":
                view = AnyView(OverlaySettings().frame(width: 520))
                size = CGSize(width: 520, height: 1760)
            case "settings-general":
                view = AnyView(GeneralSettings().frame(width: 520))
                size = CGSize(width: 520, height: 2380)
            case "overlays", "overlays-item", "overlays-aram", "loading", "loading-aram":
                // (The preview shows everything a held Tab would, so this only makes it explicit.)
                if scene == "overlays-aram" { OverlayManager.shared.debugTabOverride = true }
                view = AnyView(OverlayGallery())
                size = CGSize(width: 700, height: 640)
            case "probuilds":
                // As tall as its rows need, so the track can add rows without editing the runner.
                view = AnyView(ProBuildsSection().padding(20).frame(width: 900).fixedSize(horizontal: false, vertical: true).background(Palette.canvas))
                natural = true
            case "menubar":
                // The menu's content on a plain background, at the size it asks for.
                view = AnyView(VStack(alignment: .leading, spacing: 6) { MenuBarContent() }.padding(12).background(Palette.canvas).fixedSize())
                natural = true
            case "tilt":
                view = AnyView(TiltReminderPreview().padding(20).frame(width: 480, alignment: .topLeading).fixedSize(horizontal: false, vertical: true).background(Palette.canvas))
                natural = true
            default:
                view = AnyView(RootView())
            }

            let host = NSHostingView(rootView: view.withAppEnvironment())
            if natural { size = host.fittingSize }
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance == "light" ? .aqua : .darkAqua)
            window.contentView = host
            window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
            window.orderFrontRegardless()
            self.window = window

            try? await Task.sleep(for: .seconds(2))
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: output))
            }
            window.orderOut(nil)
        }
    }
}

extension SnapshotRunner.Delegate {
    /// Which part of a game a scene shows.
    static func stage(_ scene: String) -> GameMonitor.DemoStage {
        switch scene {
        case "champselect", "draft", "draft-noslot", "pickboard", "situational", "probuilds": .champSelect
        case "loading", "plan-loading", "loading-aram": .loadingScreen
        default: .inGame
        }
    }

    static func mode(_ scene: String) -> GameMonitor.DemoMode {
        ["overlays-aram", "loading-aram"].contains(scene) ? .aramMayhem : .ranked
    }

    /// Diagnostic: the TFT Comps screen's data from trimmed samples of OP.GG's and Riot's files.
    @MainActor
    static func tftTest() {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        guard let parsed = try? TFTStore.parseDecks(Data(Fixtures.tftDecks.utf8)) else {
            check("TFT comps", false, "did not decode")
            return
        }
        let decks: [TFTDeck] = parsed.decks
        let names: [String] = decks.map(\.name)
        // The OP comp comes first; the entry without an id is dropped.
        let listOK: Bool = names == ["Classical Jhin", "Slayer Viego"] && parsed.games == 761944 && decks.first?.tier == "OP"
        check("TFT comps", listOK, "\(decks.count) of 3 entries kept, best tier first: \(names), over \(parsed.games ?? 0) games")
        guard let viego = decks.first(where: { $0.id == "deck-s" }), let jhin = decks.first(where: { $0.id == "deck-op" }) else {
            check("TFT board", false, "a comp is missing")
            return
        }
        let order: [String] = viego.final.unitsByImportance.map(\.key)
        let carry: TFTUnit? = viego.final.unit(x: 2, y: 3)
        let mel: TFTUnit? = viego.final.unit(x: 7, y: 1)
        let boardOK: Bool = order == ["DA_Viego19", "DA_Mel19", "DA_Braum19"] && carry?.key == "DA_Viego19" && carry?.items.count == 3
            && mel?.items == ["DA_BlueBuff"] && mel?.stars == 3 && viego.final.hasPositions
        check("TFT board", boardOK, "carries first: \(order); Viego on hex 2,3 with \(carry?.items.count ?? 0) items; an empty item slot is skipped")
        let traits: [String] = viego.final.traits.map { "\($0.units) \($0.key)" }
        let stagesOK: Bool = viego.stages == [.early, .final] && viego.early?.level == 5 && viego.early?.units.first?.key == "DA_Braum19"
            && viego.board(.middle) == viego.final && traits.first == "4 DA_Slayer19" && viego.final.traits.last?.isActive == false
        check("TFT stages and traits", stagesOK, "boards: \(viego.stages.map(\.rawValue)), the early one at level \(viego.early?.level ?? 0); traits, highest tier first: \(traits)")
        // OP.GG sends 0, 0 when it has no hex; an unreadable unit is skipped, the rest of the comp stays.
        let unplacedOK: Bool = !jhin.final.hasPositions && jhin.final.units.count == 2 && jhin.final.unit(x: 0, y: 0) == nil && jhin.stages == [.final]
        check("TFT comp without positions", unplacedOK, "\(jhin.final.units.count) of 3 units kept, none on a hex, \(jhin.stages.count) board")

        guard let recipes = try? TFTStore.parseRecipes(Data(Fixtures.tftItems.utf8)) else {
            check("TFT item recipes", false, "did not decode")
            return
        }
        let sword = "DA_Component_BFSword"
        let bow = "DA_Component_RecurveBow"
        let sheetOK: Bool = recipes.components == [sword, bow] && recipes.item(sword, sword) == "DA_Deathblade"
            && recipes.item(sword, bow) == "DA_GiantSlayer" && recipes.item(bow, sword) == "DA_GiantSlayer" && recipes.item(bow, bow) == "DA_RedBuff"
        let textOK: Bool = recipes.descriptions["DA_Deathblade"] == "Gain 55% Attack Damage.\n\nDeal 10% bonus damage."
            && recipes.descriptions["DA_GiantSlayer"] == "Deal more damage to tanks."
        check("TFT item recipes", sheetOK && textOK, "\(recipes.components.count) components in the sheet's order (the Spatula isn't one), either order of two gives the item, descriptions without markup: \(textOK)")

        let statics = TFTStore.statics(champions: Data(Fixtures.tftChampions.utf8), items: Data(Fixtures.tftItemsStatic.utf8),
                                       traits: Data(Fixtures.tftTraits.utf8), patch: "16.23.1")
        let icon: String = statics.championIcon("DA_Viego19")?.absoluteString ?? ""
        let spaced: String = statics.itemIcon("DA_Component_BFSword")?.absoluteString ?? ""
        let namesOK: Bool = statics.championName("DA_Braum19") == "Braum" && statics.champions["DA_Viego19"]?.cost == 4 && statics.traitName("DA_RnB19") == "R&B"
            && statics.champions.count == 2
        let urlsOK: Bool = icon == "https://ddragon.leagueoflegends.com/cdn/16.23.1/img/tft-champion/DA_Viego19.png"
            && spaced.hasSuffix("/img/tft-item/DA%20Component%20BFSword.png")
        let fallbackOK: Bool = statics.championName("DA_MissFortune19") == "Miss Fortune" && TFTStatic().championIcon("DA_Viego19") == nil
        check("TFT names and icons", namesOK && urlsOK && fallbackOK,
              "\(statics.champions.count) champions (one keyed by a path, one unreadable entry skipped), icon \(icon); an id Riot's file lacks reads \(statics.championName("DA_MissFortune19"))")

        // The Items list: every kind in its order and by name within it, with what a built item is made from.
        let catalog: [String] = recipes.catalog.map(\.name)
        let crown: [String] = recipes.entry("DA_TacticiansCrown")?.parts ?? []
        let fromSword: [String] = recipes.made(from: sword).map(\.name)
        let catalogOK: Bool = catalog == ["B.F. Sword", "Recurve Bow", "Spatula", "Deathblade", "Giant Slayer", "Red Buff", "Tactician's Crown", "Radiant Deathblade"]
            && recipes.entry("DA_GiantSlayer")?.parts == [sword, bow] && crown == ["DA_Component_Spatula", "DA_Component_Spatula"]
            && recipes.entry("DA_DeathbladeRadiant")?.category == .radiant && fromSword == ["Deathblade", "Giant Slayer"]
        check("TFT item list", catalogOK, "\(catalog.count) items by kind then name; Giant Slayer is \(recipes.entry("DA_GiantSlayer")?.parts.count ?? 0) components, a B.F. Sword makes \(fromSword)")

        // Descriptions are the game's tooltips: icon tokens and the "?" the game fills in as it is played come out,
        // a sentence that really is a question stays.
        let stat: String = TFTRecipes.plain("%i:scaleAD% +10% Attack Damage")
        let blade: String = TFTRecipes.plain("Gain 15% additional Attack Damage from all sources.?")
        let hats: String = TFTRecipes.plain("The holder dons a Hat on each takedown.<br><br>Current Hats: ?")
        let gold: String = TFTRecipes.plain("Attacks have a chance to drop 1 gold.<br><br>Gold generated this game: ? %i:gold<br><br><i>Unique</i>")
        let beast: String = TFTRecipes.plain("Gain XP equal to 20% of your Player Health (?? XP).")
        let pan: String = TFTRecipes.plain("...why else would it be here?")
        let lich: String = TFTRecipes.plain("The holder’s first attack after each Ability cast deals ? bonus magic damage.<br><br>Damage increases based on Stage.")
        let aegis: String = TFTRecipes.plain("Every 2.5 seconds, steal 3 Armor from enemies within 1-hex and heal ? of the holder's Armor.")
        let amountOK: Bool = lich == "The holder’s first attack after each Ability cast deals some bonus magic damage.\n\nDamage increases based on Stage."
            && aegis.hasSuffix("and heal some of the holder's Armor.")
        let tooltipOK: Bool = amountOK && stat == "+10% Attack Damage" && blade == "Gain 15% additional Attack Damage from all sources."
            && hats == "The holder dons a Hat on each takedown." && gold == "Attacks have a chance to drop 1 gold.\n\nUnique"
            && beast == "Gain XP equal to 20% of your Player Health." && pan == "...why else would it be here?"
        check("TFT item text", tooltipOK, "a component reads \"\(stat)\"; counters the game keeps are left out; a real question stays: \"\(pan)\"")

        // A unit's builds: most played first whatever order they came in, a share of the unit's games each, and the
        // single items counted once per build.
        guard let builds = try? TFTStore.parseUnitBuilds(Data(Fixtures.tftUnitBuilds.utf8)) else {
            check("TFT unit builds", false, "did not decode")
            return
        }
        let played: [Int] = builds.builds.map(\.games)
        let top: TFTUnitBuilds.Build? = builds.builds.first
        let held: [String] = builds.items.map { "\($0.item.replacingOccurrences(of: "DA_", with: "")) \($0.games)" }
        let rageblade: Double = builds.items.first?.avgPlacement ?? 0
        let buildsOK: Bool = builds.games == 1000 && played == [400, 100, 50] && top?.items.last == "DA_LastWhisper" && top?.share == 0.4 && top?.avgPlacement == 3.9
        let heldOK: Bool = held == ["GuinsoosRageblade 550", "InfinityEdge 550", "LastWhisper 400", "Deathblade 100"] && abs(rageblade - 2195.0 / 550.0) < 0.0001
            && builds.items.first?.share == 0.55
        let bare = try? TFTStore.parseUnitBuilds(Data("[]".utf8))
        let none = try? TFTStore.parseUnitBuilds(Data(#"{"data": []}"#.utf8))
        let broken = try? TFTStore.parseUnitBuilds(Data(#"{"error": "no"}"#.utf8))
        let emptyOK: Bool = bare?.isEmpty == true && none?.isEmpty == true && none?.games == 0 && broken == nil
        check("TFT unit builds", buildsOK && heldOK && emptyOK,
              "\(builds.builds.count) of 6 rows kept, most played first: \(played) of \(builds.games) games; items held: \(held); a unit OP.GG has nothing on reads as an empty list")

        let holders: [TFTItemHolder] = (try? TFTStore.parseHolders(Data(Fixtures.tftItemHolders.utf8))) ?? []
        let holding: [String] = holders.map { "\($0.unit.replacingOccurrences(of: "DA_", with: "")) \($0.games)" }
        let wrapped: [TFTItemHolder] = (try? TFTStore.parseHolders(Data(#"{"data": [{"characterId": "DA_Jinx19", "totalCount": 3}]}"#.utf8))) ?? []
        check("TFT item holders", holding == ["Jinx19 912", "Vayne19 530"] && holders.first?.avgPlacement == 4.18 && wrapped.count == 1,
              "\(holders.count) of 5 rows kept, most games first: \(holding); the list reads bare or wrapped")

        // The search field: every word typed has to be in the comp's name, its units or its active traits; what
        // matches keeps OP.GG's order.
        func found(_ query: String) -> [String] { TFTSearch.decks(decks, query: query, statics: statics).map(\.id) }
        let byUnit: [String] = found("viego")
        let shared: [String] = found(" Braum ")
        let twoWords: [String] = found("JHIN, jazz")
        let inactive: [String] = found("mosher")
        let searchOK: Bool = byUnit == ["deck-s"] && shared == ["deck-op", "deck-s"] && twoWords == ["deck-op"] && inactive.isEmpty
            && found("").count == 2 && found("slayer").count == 1 && found("jhin viego").isEmpty
        let keysOK: Bool = TFTSearch.key("B.F. Sword") == "bf sword" && TFTSearch.key("Kai'Sa") == "kaisa" && TFTSearch.terms("  K/DA,  Ahri ") == ["kda", "ahri"]
            && TFTSearch.matches("Zz'Rot Portal", ["zzrot"]) && !TFTSearch.matches("Red Buff", ["blue"])
        check("TFT search", searchOK && keysOK,
              "viego: \(byUnit); Braum: \(shared); two words: \(twoWords); a trait that isn't active finds \(inactive.count); punctuation and case don't matter: \(keysOK)")

        // The Units list: cheapest first, then by name; a unit without a cost isn't one; two forms of one champion
        // are told apart.
        var forms = TFTStatic()
        forms.champions = ["DA_AkaliKDA19": .init(name: "Akali", cost: 5), "DA_Akali_TrueDamage19": .init(name: "Akali", cost: 5),
                           "DA_Annie19": .init(name: "Annie", cost: 2), "DA_Dummy19": .init(name: "Target Dummy")]
        let listed: [String] = forms.units.map { "\($0.name) \($0.cost)" }
        let own: [String] = statics.units.map(\.name)
        let half = TFTStore.statics(champions: Data(Fixtures.tftChampions.utf8), items: nil, traits: nil, patch: "16.23.1")
        let completeOK: Bool = statics.isComplete && !half.isComplete && half.filled(from: statics).isComplete && half.filled(from: statics).champions.count == 2
        check("TFT units", listed == ["Annie 2", "Akali KDA 5", "Akali True Damage 5"] && own == ["Braum", "Viego"] && completeOK,
              "\(listed); the sample set: \(own); names and icons that came without the items and traits are filled in by the next load: \(completeOK)")
    }

    /// Diagnostic: the LP graph's line, worked back from a rank with each game's LP change.
    @MainActor
    static func lpHistoryTest() {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func game(_ id: Int, hoursAgo: Double, lp: Int?, queue: Int = 420, remake: Bool = false) -> SessionStore.Game {
            SessionStore.Game(id: id, endedAt: now.addingTimeInterval(-hoursAgo * 3600), championId: 103, queueId: queue, win: (lp ?? 0) > 0,
                              remake: remake, lpDelta: lp, kills: 0, deaths: 0, assists: 0, cs: 0, durationSec: 1800, visionScore: nil, damage: nil)
        }
        // Newest first: +20, −18, +21, then a Flex game, a remake and a game whose LP never arrived, then +22.
        let games: [SessionStore.Game] = [
            game(1, hoursAgo: 1, lp: 20), game(2, hoursAgo: 2, lp: -18), game(3, hoursAgo: 3, lp: 21), game(4, hoursAgo: 4, lp: 19, queue: 440),
            game(5, hoursAgo: 5, lp: 0, remake: true), game(6, hoursAgo: 6, lp: nil), game(7, hoursAgo: 7, lp: 22),
        ]
        let goldOne = RankInfo(tier: "GOLD", division: "I", leaguePoints: 43, wins: 0, losses: 0)
        let solo = LPHistory(games: games, queue: LPHistory.soloQueue, current: goldOne)
        let ids: [Int] = solo.points.map(\.id)
        let after: [Int] = solo.points.map(\.after)
        let began = LPHistory.rank(at: solo.start)
        let soloOK: Bool = ids == [7, 3, 2, 1] && after == [1520, 1541, 1523, 1543] && solo.start == 1498 && solo.net == 45 && solo.isAbsolute
        check("LP graph", soloOK && began.title == "Gold II" && began.lp == 98,
              "Gold I 43 LP now, four ranked games back: \(after) on the ladder, from \(began.title) \(began.lp) LP, net \(solo.net)")
        // The game whose LP never arrived sits between games 7 and 3: counted there, not drawn through.
        let gaps: [Int] = solo.points.map(\.missingBefore)
        // The match history knows of more: one before everything shown (changes nothing), one between games 3 and 2,
        // one already in the log, a Flex game, a remake, and two after the newest game.
        func played(_ id: Int, hoursAgo: Double, queue: Int = 420, minutes: Int = 30) -> HistoryGame {
            let me = HistoryPlayer(id: 1, puuid: nil, name: nil, championId: 103, teamId: 100, win: true, kills: 0, deaths: 0, assists: 0,
                                   cs: 0, gold: 0, damage: 0, vision: 0, level: 1, items: [], spells: [], keystone: nil, secondaryStyle: nil)
            return HistoryGame(gameId: id, createdAt: now.addingTimeInterval(-hoursAgo * 3600 - Double(minutes) * 60), durationSeconds: minutes * 60,
                               queueId: queue, mapId: 11, gameMode: "CLASSIC", me: me, endedInRemake: false)
        }
        let history: [HistoryGame] = [
            played(90, hoursAgo: 9), played(91, hoursAgo: 2.5), played(2, hoursAgo: 2), played(92, hoursAgo: 2.2, queue: 440),
            played(93, hoursAgo: 1.5, minutes: 3), played(94, hoursAgo: 0.5), played(95, hoursAgo: 0.2),
        ]
        let dates: [Date] = LPHistory.unrecorded(history: history, recorded: games, queue: LPHistory.soloQueue)
        let withHistory = LPHistory(games: games, queue: LPHistory.soloQueue, current: goldOne, unrecorded: dates)
        let historyGaps: [Int] = withHistory.points.map(\.missingBefore)
        let gapsOK: Bool = gaps == [0, 1, 0, 0] && solo.missingAfter == 0 && solo.missing == 1
            && dates.count == 4 && historyGaps == [0, 1, 1, 0] && withHistory.missingAfter == 2 && withHistory.missing == 4
            && withHistory.points.map(\.after) == after
        check("LP graph gaps", gapsOK,
              "a game with no LP counts before the game after it: \(gaps); with \(dates.count) more from the match history: \(historyGaps) and "
              + "\(withHistory.missingAfter) after the newest (\(withHistory.missing) in all); the points themselves don't move")
        let noteOK: Bool = LPGraphSection.missingNote(solo).contains("1 ranked game here has") && LPGraphSection.missingNote(withHistory).contains("2 of them came after")
        check("LP graph gap note", noteOK, LPGraphSection.missingNote(withHistory))
        // Two accounts on one Mac: a game belongs to the account it was recorded for; one saved before the log kept
        // the account, or looked at while League is closed, counts for whoever asks.
        var mine = game(20, hoursAgo: 1, lp: 15)
        mine.puuid = "account-a"
        let unlabelled = game(21, hoursAgo: 2, lp: 15)
        let accountsOK: Bool = mine.belongs(to: "account-a") && !mine.belongs(to: "account-b") && mine.belongs(to: nil)
            && unlabelled.belongs(to: "account-b")
        let kept: Bool = (try? JSONDecoder().decode(SessionStore.Game.self, from: JSONEncoder().encode(mine)))?.puuid == "account-a"
        let old = #"{"id":1,"endedAt":0,"championId":103,"queueId":420,"win":true,"remake":false,"lpDelta":20,"kills":1,"deaths":2,"assists":3,"cs":4,"durationSec":5}"#
        let reads: Bool = (try? JSONDecoder().decode(SessionStore.Game.self, from: Data(old.utf8)))?.puuid == nil
            && (try? JSONDecoder().decode(SessionStore.Game.self, from: Data(old.utf8)))?.lpDelta == 20
        check("LP graph per account", accountsOK && kept && reads,
              "a game recorded for one account isn't another's; the account is saved with the game: \(kept); a game saved by an earlier version still reads: \(reads)")
        // No rank to start from: the running total from zero. Flex is its own ladder.
        let unranked = LPHistory(games: games, queue: LPHistory.soloQueue, current: nil)
        let totals: [Int] = unranked.points.map(\.after)
        let flex = LPHistory(games: games, queue: LPHistory.flexQueue, current: RankInfo(tier: "SILVER", division: "IV", leaguePoints: 19, wins: 0, losses: 0))
        let otherOK: Bool = totals == [22, 43, 25, 45] && unranked.start == 0 && !unranked.isAbsolute && flex.points.map(\.after) == [819] && flex.start == 800
        check("LP graph without a rank, and Flex", otherOK, "running total \(totals); Flex: \(flex.points.map(\.after)) from \(flex.start)")
        let apex = LPHistory.rank(at: 3112)
        let namesOK: Bool = LPHistory.shortRank(at: 1543) == "G1" && LPHistory.shortRank(at: 1200) == "G4" && LPHistory.shortRank(at: 2900) == "M+"
            && apex.title == "Master+" && apex.lp == 312
        let lines: [Int] = LPHistory.gridLines(lowest: 1210, highest: 2390)
        check("LP graph ranks and lines", namesOK && LPHistory.gridLines(lowest: 1484, highest: 1557) == [1500] && lines == [1400, 1600, 1800, 2000, 2200],
              "1543 is \(LPHistory.shortRank(at: 1543)), 3112 is \(apex.title) \(apex.lp) LP; lines for a wide range: \(lines)")
        let ladderOK: Bool = PostGameTracker.ladderPoints(goldOne) == LPHistory.ladderPoints(goldOne) && LPHistory.ladderPoints(goldOne) == 1543
        check("LP graph uses the recorder's ladder", ladderOK, "Gold I 43 LP is \(LPHistory.ladderPoints(goldOne) ?? -1) for both")
    }

    /// Diagnostic: Riot IDs out of a pasted champ select chat, and pinning players.
    @MainActor
    static func lobbyPasteTest() {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        let chat = "Moonlit Fox #NA1 joined the lobby\nNoxian Axe #TOP1 joined the lobby\nInsec Pending #LEE joined the lobby"
        let lines: [String] = LobbyPaste.riotIDs(from: chat)
        let joined: [String] = LobbyPaste.riotIDs(from: chat.replacingOccurrences(of: "\n", with: " "))
        let expected: [String] = ["Moonlit Fox#NA1", "Noxian Axe#TOP1", "Insec Pending#LEE"]
        let listed: [String] = LobbyPaste.riotIDs(from: "Faker#KR1 Hide on bush#KR1, Lee Sin Main # EUW")
        let listedOK: Bool = listed == ["Faker#KR1", "Hide on bush#KR1", "Lee Sin Main#EUW"]
        check("lobby paste", lines == expected && joined == expected && listedOK,
              "\(lines.count) players from the chat, the same when its lines run together; a plain list gives \(listed)")
        let once: [String] = LobbyPaste.riotIDs(from: "A B#NA1\na b#na1\nC#EUW")
        let many: Int = LobbyPaste.riotIDs(from: (1...14).map { "Player \($0)#NA1" }.joined(separator: "\n")).count
        let edgesOK: Bool = once == ["A B#NA1", "C#EUW"] && many == LobbyPaste.limit && LobbyPaste.riotIDs(from: "no ids here").isEmpty
            && !LobbyPaste.isLobby("Hide on bush#KR1") && LobbyPaste.riotIDs(from: "Name#TOOLONGTAG").isEmpty
        check("lobby paste edges", edgesOK, "a name pasted twice counts once (\(once)), \(many) of 14 kept, one Riot ID is not a lobby")
        // The Paste Lobby button: the clipboard as it is, every line of it.
        let whole: LobbyPaste.Clipboard = LobbyPaste.clipboard(chat)
        let single: LobbyPaste.Clipboard = LobbyPaste.clipboard("  Hide on bush #KR1\n")
        let prose: LobbyPaste.Clipboard = LobbyPaste.clipboard("gl hf everyone")
        let blank: LobbyPaste.Clipboard = LobbyPaste.clipboard(" \n")
        let nothing: LobbyPaste.Clipboard = LobbyPaste.clipboard(nil)
        let kinds: Bool = whole == .lobby(expected) && single == .player("Hide on bush#KR1") && prose == .noRiotIDs && blank == .empty && nothing == .empty
        let notes: Bool = whole.note == nil && single.note == nil && prose.note != nil && nothing.note != nil
        check("paste lobby", kinds && notes,
              "the copied chat is a lobby of \(expected.count), one Riot ID is a player, text without one and an empty clipboard say why nobody was looked up: \(kinds && notes)")
        // One line of the chat typed or pasted into the field is that player, and a clock in front of a name isn't part of it.
        let oneLine: [String] = LobbyPaste.riotIDs(from: "Noxian Axe #TOP1 joined the lobby")
        let stamped: [String] = LobbyPaste.riotIDs(from: "[12:01] Noxian Axe #TOP1 joined the lobby\n[12:02 PM] Moonlit Fox #NA1 joined the lobby\n12:03:44 Insec Pending#LEE")
        let digits: [String] = LobbyPaste.riotIDs(from: "100 Thieves Fan#NA1, 12Monkeys#EUW")
        check("lobby paste, one line and timestamps", oneLine == ["Noxian Axe#TOP1"] && stamped == ["Noxian Axe#TOP1", "Moonlit Fox#NA1", "Insec Pending#LEE"]
                && digits == ["100 Thieves Fan#NA1", "12Monkeys#EUW"],
              "one chat line: \(oneLine); with clocks in front: \(stamped); names that start with digits keep them: \(digits)")

        // Pinning: newest first, whatever the capitals, and the oldest goes when there are too many.
        var pins: [String] = []
        for index in 1...PlayerLookupStore.maxFavorites + 2 { pins = PlayerLookupStore.toggled("Player\(index)#NA1", in: pins) }
        let capped: Bool = pins.count == PlayerLookupStore.maxFavorites && pins.first == "Player\(PlayerLookupStore.maxFavorites + 2)#NA1" && !pins.contains("Player1#NA1")
        let unpinned: [String] = PlayerLookupStore.toggled("player5#na1", in: pins)
        check("lookup favourites", capped && unpinned.count == pins.count - 1 && !unpinned.contains("Player5#NA1"),
              "\(pins.count) pins kept of \(PlayerLookupStore.maxFavorites + 2), newest first; unpinning ignores capitals")
    }

    /// Diagnostic: shortcuts as they are kept, shown and checked before one is taken.
    @MainActor
    static func hotkeyBindingTest() {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        // Unchanged, every shortcut is the ⌃⇧ letter it has always been.
        let defaults: [String] = HotkeyAction.allCases.map { $0.defaultBinding.label }
        let expectedDefaults: [String] = ["⌃⇧O", "⌃⇧M", "⌃⇧B", "⌃⇧D", "⌃⇧N", "⌃⇧C"]
        let carbon: Bool = HotkeyAction.allCases.allSatisfy { $0.defaultBinding.carbonModifiers == UInt32(controlKey | shiftKey) }
        let distinct: Bool = Set(HotkeyAction.allCases.map(\.defaultBinding)).count == HotkeyAction.allCases.count
        check("shortcut defaults", defaults == expectedDefaults && carbon && distinct,
              "\(defaults.joined(separator: " ")), all ⌃⇧ for Carbon: \(carbon), no two alike: \(distinct)")

        // What can be a shortcut: something with ⌃, ⌥ or ⌘, since the keys are taken away from the game.
        let optionF5 = HotkeyBinding(keyCode: kVK_F5, option: true)
        let shiftC = HotkeyBinding(keyCode: kVK_ANSI_C, shift: true)
        let bare = HotkeyBinding(keyCode: kVK_ANSI_C)
        let all = HotkeyBinding(keyCode: kVK_ANSI_K, control: true, option: true, shift: true, command: true)
        let usable: Bool = optionF5.isUsable && all.isUsable && !shiftC.isUsable && !bare.isUsable
        let labels: Bool = optionF5.label == "⌥F5" && all.label == "⌃⌥⇧⌘K" && all.keys == ["⌃", "⌥", "⇧", "⌘", "K"]
        let allCarbon: Bool = all.carbonModifiers == UInt32(controlKey | optionKey | shiftKey | cmdKey)
        let menu: Bool = HotkeyAction.overlay.defaultBinding.keyboardShortcut != nil && optionF5.keyboardShortcut == nil
        check("shortcut keys", usable && labels && allCarbon && menu,
              "\(optionF5.label) and \(all.label) can be shortcuts, \(shiftC.label) and a bare \(bare.label) can't: \(usable); "
              + "labels \(labels), Carbon modifiers \(allCarbon), a menu shows only single characters: \(menu)")

        // Two actions can't have the same keys.
        var changed: [HotkeyAction: HotkeyBinding] = [.dragon: optionF5]
        func current(_ action: HotkeyAction) -> HotkeyBinding { changed[action] ?? action.defaultBinding }
        let copyKeys = HotkeyAction.copyTimers.defaultBinding
        let taken: HotkeyAction? = HotkeyBindings.conflict(copyKeys, for: .baron, current: current)
        let own: HotkeyAction? = HotkeyBindings.conflict(copyKeys, for: .copyTimers, current: current)
        let moved: HotkeyAction? = HotkeyBindings.conflict(optionF5, for: .baron, current: current)
        // The keys Dragon gave up are free again.
        let freed: HotkeyAction? = HotkeyBindings.conflict(HotkeyAction.dragon.defaultBinding, for: .baron, current: current)
        changed = [:]
        check("shortcut conflicts", taken == .copyTimers && own == nil && moved == .dragon && freed == nil,
              "\(copyKeys.label) for Baron is taken by \(taken?.rawValue ?? "nothing"), for itself by \(own?.rawValue ?? "nothing"); "
              + "\(optionF5.label) by \(moved?.rawValue ?? "nothing"); the keys Dragon gave up by \(freed?.rawValue ?? "nothing")")

        // Kept as JSON; what can't be read, or names an action this version doesn't have, is no change.
        let stored: [String: HotkeyBinding] = [HotkeyAction.dragon.rawValue: optionF5, "retired": all]
        let back: [String: HotkeyBinding] = HotkeyBindings.decode(HotkeyBindings.encode(stored))
        let garbage: [String: HotkeyBinding] = HotkeyBindings.decode(Data("not json".utf8))
        let none: [String: HotkeyBinding] = HotkeyBindings.decode(nil)
        check("shortcuts kept", back == [HotkeyAction.dragon.rawValue: optionF5] && garbage.isEmpty && none.isEmpty,
              "\(back.count) of \(stored.count) read back (an unknown action dropped), \(garbage.count) from unreadable data, \(none.count) from none")
    }

    /// Diagnostic: which of the lane opponent's items are worth a note, and that each is noted once.
    @MainActor
    static func itemAlertTest() {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        func item(_ total: Int, from: [Int]) -> ItemInfo {
            ItemInfo(id: 1, name: "x", total: total, base: 0, from: from, tags: [], onSummonersRift: true)
        }
        // A completed item, a component, boots, and a basic item that costs a lot but is built from nothing.
        let finished: Bool = ItemAlerts.isFinished(item(3400, from: [1038, 1018]))
        let component: Bool = ItemAlerts.isFinished(item(1300, from: [1036]))
        let boots: Bool = ItemAlerts.isFinished(item(1100, from: [1001]))
        let basic: Bool = ItemAlerts.isFinished(item(2000, from: []))
        let missing: Bool = ItemAlerts.isFinished(nil)
        check("items worth a note", finished && !component && !boots && !basic && !missing,
              "a 3400 gold item built from parts: \(finished); a 1300 gold part: \(component); boots: \(boots); "
              + "a basic item: \(basic); an item Data Dragon doesn't know: \(missing)")

        func new(_ previous: [Int], _ current: [Int]) -> [Int] {
            ItemAlerts.finished(previous: previous, current: current) { $0 >= 3000 }
        }
        let first: [Int] = new([1055], [1055, 3031])
        let second: [Int] = new([3031], [3031, 1038, 3031])
        let same: [Int] = new([3031, 3036], [3036, 3031])
        let sold: [Int] = new([3031, 3036], [3036])
        check("items noted once", first == [3031] && second == [3031] && same.isEmpty && sold.isEmpty,
              "a first item: \(first); a second copy of it: \(second); the same items in another order: \(same); one sold: \(sold)")
    }

    /// Diagnostic: an overlay window is above a full-screen game (over the shield of a captured display) and can join
    /// another app's full-screen Space, and a tile left off the screen by a resolution change is brought back.
    @MainActor
    static func overlayWindowTest() {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        let window = OverlayWindow(content: Text("x"))
        let shield: Int = Int(CGShieldingWindowLevel())
        let behavior: NSWindow.CollectionBehavior = window.collectionBehavior
        let joins: Bool = behavior.contains(.canJoinAllSpaces) && behavior.contains(.fullScreenAuxiliary)
        let passive: Bool = window.styleMask.contains(.nonactivatingPanel) && !window.canBecomeKey && !window.hidesOnDeactivate
        let aboveGame: Bool = window.level.rawValue > shield && window.level.rawValue > NSWindow.Level.screenSaver.rawValue
        check("overlay above full screen", aboveGame && joins && passive,
              "level \(window.level.rawValue), the display shield is \(shield) and the screen saver level \(NSWindow.Level.screenSaver.rawValue); joins every Space and full-screen apps: \(joins); never takes focus: \(passive)")
        window.close()

        // A 1512 x 982 desktop, then the game switches the display to 1280 x 800.
        let desktop = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let game = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let lanes = CGRect(x: 1082, y: 700, width: 360, height: 242)   // top-right of the desktop
        let hud = CGRect(x: 10, y: 400, width: 196, height: 258)       // down the left edge
        let unmoved: Bool = OverlayWindow.onScreen(lanes, screens: [desktop]) == lanes && OverlayWindow.onScreen(hud, screens: [game]) == hud
        let moved: CGRect = OverlayWindow.onScreen(lanes, screens: [game])
        let movedOK: Bool = game.contains(moved) && moved.size == lanes.size && moved.maxX == game.maxX && moved.maxY == game.maxY
        // Off every screen: onto the first one. On a second display: left there. Taller than the screen: its top stays in view.
        let lost: CGRect = OverlayWindow.onScreen(CGRect(x: 5000, y: -900, width: 196, height: 258), screens: [game])
        let second = CGRect(x: 1280, y: 0, width: 1920, height: 1080)
        let onSecond = CGRect(x: 1400, y: 500, width: 196, height: 258)
        let tall: CGRect = OverlayWindow.onScreen(CGRect(x: -20, y: 100, width: 196, height: 900), screens: [game])
        let edgesOK: Bool = game.contains(lost) && OverlayWindow.onScreen(onSecond, screens: [game, second]) == onSecond
            && tall.maxY == game.maxY && tall.minX == game.minX
        // Holding Tab: the Tab section hangs under the HUD when there is room, and goes beside it when the screen ends first.
        let tabSize = CGSize(width: 196, height: 290)
        let roomy: CGPoint = OverlayWindow.tabOrigin(hud: hud, tabSize: tabSize, screen: desktop)
        let lowHUD = CGRect(x: 10, y: 200, width: 196, height: 258)
        let beside: CGPoint = OverlayWindow.tabOrigin(hud: lowHUD, tabSize: tabSize, screen: game)
        let rightHUD = CGRect(x: 1074, y: 100, width: 196, height: 258)
        let leftOf: CGPoint = OverlayWindow.tabOrigin(hud: rightHUD, tabSize: tabSize, screen: game)
        let shortHUD = CGRect(x: 10, y: 20, width: 196, height: 100)
        let lowered: CGPoint = OverlayWindow.tabOrigin(hud: shortHUD, tabSize: tabSize, screen: game)
        func fits(_ origin: CGPoint) -> Bool { game.contains(CGRect(x: origin.x, y: origin.y - tabSize.height, width: tabSize.width, height: tabSize.height)) }
        let underOK: Bool = roomy == CGPoint(x: 10, y: 394)
        let besideOK: Bool = beside == CGPoint(x: 212, y: 458) && leftOf == CGPoint(x: 872, y: 358) && lowered == CGPoint(x: 212, y: 290)
        let allFit: Bool = fits(beside) && fits(leftOf) && fits(lowered)
        check("Tab section on screen", underOK && besideOK && allFit,
              "under the HUD at \(Int(roomy.x)),\(Int(roomy.y)) when there is room; with the HUD low on a 1280 x 800 screen it goes beside it at \(Int(beside.x)),\(Int(beside.y)), left of a HUD at the right edge at \(Int(leftOf.x)),\(Int(leftOf.y)); all of it on screen: \(allFit)")
        check("overlay kept on screen", unmoved && movedOK && edgesOK,
              "a tile that fits stays put; Lanes at \(Int(lanes.minX)),\(Int(lanes.minY)) on a 1512 x 982 desktop moves to \(Int(moved.minX)),\(Int(moved.minY)) when the game runs at 1280 x 800; one off every screen comes back to \(Int(lost.minX)),\(Int(lost.minY)); a second display is left alone")
    }

    /// Diagnostic: the line ⌃⇧C copies for team chat, on a tracker of its own (the clipboard is never touched here).
    @MainActor
    static func spellTimerChatTest() {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        let sample: [CooldownTracker.Tracked] = [
            .init(champion: "Yasuo", spell: "Flash", readyAt: 755.4), .init(champion: "Zed", spell: "Ignite", readyAt: 842),
        ]
        let line: String? = CooldownTracker.chatLine(sample)
        check("spell timer chat line", line == "Yasuo Flash 12:35, Zed Ignite 14:02" && CooldownTracker.chatLine([]) == nil,
              line ?? "nil")
        // The preview's enemies: mark one spell each on two of them, the second one earlier.
        let enemies: [LivePlayer] = (GameMonitor.shared.live?.allPlayers ?? []).filter { !$0.isBlueSide }
        let tracker = CooldownTracker()
        var marked = 0
        for (index, start) in [(0, 100.0), (1, 40.0)] where index < enemies.count {
            if let spell = DataDragon.shared.spell(live: enemies[index].summonerSpells?.summonerSpellOne) {
                tracker.toggle(player: enemies[index], slot: 0, spell: spell, now: start)
                marked += 1
            }
        }
        let down: [CooldownTracker.Tracked] = tracker.tracked(enemies: enemies, now: 100)
        let times: [Double] = down.map(\.readyAt)
        let later: [CooldownTracker.Tracked] = tracker.tracked(enemies: enemies, now: 5000)
        let orderOK: Bool = down.count == marked && marked == 2 && times == times.sorted() && later.isEmpty
        check("spell timers down", orderOK,
              "\(down.count) of \(marked) marked spells down at 1:40 (\(CooldownTracker.chatLine(down) ?? "none")), \(later.count) long after")

        // What the tile shows under an enemy's name to type in chat: the game time each marked spell is back, in the
        // order of their two spells, and nothing once it is back or for an enemy with nothing marked.
        var typedOK: Bool = false
        var typed: [String] = []
        if enemies.count >= 3, let second = DataDragon.shared.spell(live: enemies[0].summonerSpells?.summonerSpellTwo) {
            tracker.toggle(player: enemies[0], slot: 1, spell: second, now: 130)
            typed = tracker.backAt(player: enemies[0], now: 140)
            let lines: [String] = (CooldownTracker.chatLine(tracker.tracked(enemies: [enemies[0]], now: 140)) ?? "").components(separatedBy: ", ")
            let sameTimes: Bool = Set(lines.compactMap { $0.components(separatedBy: " ").last }) == Set(typed)
            typedOK = typed.count == 2 && sameTimes && tracker.backAt(player: enemies[0], now: 5000).isEmpty
                && tracker.backAt(player: enemies[2], now: 140).isEmpty
        }
        check("spell timers to type", typedOK, "both spells marked on one enemy read \(typed.joined(separator: " · ")) under the name; nothing once they are back")

        // The clipboard follows the timers as they are marked. A pasteboard of its own stands in for the clipboard.
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        guard enemies.count >= 2,
              let firstSpell = DataDragon.shared.spell(live: enemies[0].summonerSpells?.summonerSpellOne),
              let secondSpell = DataDragon.shared.spell(live: enemies[1].summonerSpells?.summonerSpellOne) else {
            check("spell timers on the clipboard", false, "the preview has no two enemies with spells")
            return
        }
        func held() -> String { board.string(forType: .string) ?? "nothing" }
        let auto = CooldownTracker()
        auto.pasteboard = board
        auto.toggle(player: enemies[0], slot: 0, spell: firstSpell, now: 100)
        auto.syncClipboard(enemies: enemies, now: 100, userAction: true)
        let one: String = held()
        auto.toggle(player: enemies[1], slot: 0, spell: secondSpell, now: 40)
        auto.syncClipboard(enemies: enemies, now: 100, userAction: true)
        let two: String = held()
        // The second one comes back first: the poll drops it from the line.
        auto.syncClipboard(enemies: enemies, now: 350, userAction: false)
        let afterOneBack: String = held()
        let followsOK: Bool = !one.contains(", ") && one != "nothing" && two.contains(", ") && afterOneBack == one && auto.clipboardIsOurs
        check("spell timers on the clipboard", followsOK, "one marked: \(one); two: \(two); after the first is back: \(afterOneBack)")

        // Something the player copied since is never replaced by the poll, even once every spell is back.
        board.clearContents()
        board.setString("my own text", forType: .string)
        auto.syncClipboard(enemies: enemies, now: 350, userAction: false)
        auto.syncClipboard(enemies: enemies, now: 5000, userAction: false)
        let keptTheirs: Bool = held() == "my own text" && !auto.clipboardIsOurs
        // Marking a spell takes the clipboard again, and when the last spell is back the line is taken off.
        auto.toggle(player: enemies[1], slot: 0, spell: secondSpell, now: 5000)
        auto.syncClipboard(enemies: enemies, now: 5000, userAction: true)
        let again: String = held()
        auto.syncClipboard(enemies: enemies, now: 9000, userAction: false)
        let cleared: Bool = board.string(forType: .string) == nil
        // The end of a game leaves the player's own copy alone too: a line goes on, they copy over it, the game ends.
        auto.toggle(player: enemies[0], slot: 0, spell: firstSpell, now: 9000)
        auto.syncClipboard(enemies: enemies, now: 9000, userAction: true)
        board.clearContents()
        board.setString("after the game", forType: .string)
        auto.withdrawFromClipboard()
        let leftAlone: Bool = held() == "after the game"
        let tookItBack: Bool = again != "my own text" && again != "nothing"
        let aloneOK: Bool = keptTheirs && tookItBack && cleared && leftAlone
        check("spell timers leave your clipboard alone", aloneOK,
              "your own copy survived the poll: \(keptTheirs); marked again: \(again); every spell back: \(cleared ? "line taken off" : held()); your copy after the game kept: \(leftAlone)")

        // Taking a mark back shortens a line that is still on the clipboard, and never touches your own copy.
        let undo = CooldownTracker()
        undo.pasteboard = board
        let markedFirst: Bool = undo.toggle(player: enemies[0], slot: 0, spell: firstSpell, now: 100)
        undo.syncClipboard(enemies: enemies, now: 100, userAction: true)
        undo.toggle(player: enemies[1], slot: 0, spell: secondSpell, now: 100)
        undo.syncClipboard(enemies: enemies, now: 100, userAction: true)
        let clearedSecond: Bool = !undo.toggle(player: enemies[1], slot: 0, spell: secondSpell, now: 110)
        undo.syncClipboard(enemies: enemies, now: 110, userAction: false)
        let shortened: String = held()
        undo.toggle(player: enemies[1], slot: 0, spell: secondSpell, now: 120)
        undo.syncClipboard(enemies: enemies, now: 120, userAction: true)
        board.clearContents()
        board.setString("copied since", forType: .string)
        undo.toggle(player: enemies[1], slot: 0, spell: secondSpell, now: 130)
        undo.syncClipboard(enemies: enemies, now: 130, userAction: false)
        let untouched: Bool = held() == "copied since"
        check("a mark taken back", markedFirst && clearedSecond && !shortened.contains(", ") && shortened != "nothing" && untouched,
              "with the line still on the clipboard it becomes: \(shortened); after you copied something else it stays: \(held())")

        // A preview in the middle of a game borrows the tracker: the game's timers are back when it ends, and a
        // preview's own marks never reach the next one.
        let borrowed = CooldownTracker()
        borrowed.pasteboard = board
        borrowed.resetIfNewGame(77)
        borrowed.toggle(player: enemies[0], slot: 0, spell: firstSpell, now: 100)
        borrowed.setAside()
        borrowed.resetIfNewGame(1)
        let cleanPreview: Bool = borrowed.readyAt.isEmpty
        borrowed.toggle(player: enemies[1], slot: 0, spell: secondSpell, now: 10)
        borrowed.endPreview()
        let restored: Bool = borrowed.readyAt.count == 1 && borrowed.remaining(player: enemies[0], slot: 0, now: 110) != nil
        borrowed.resetIfNewGame(77)
        let stillThere: Bool = borrowed.readyAt.count == 1
        let lone = CooldownTracker()
        lone.pasteboard = board
        lone.resetIfNewGame(1)
        lone.toggle(player: enemies[0], slot: 0, spell: firstSpell, now: 10)
        lone.endPreview()
        lone.resetIfNewGame(1)
        check("spell timers and previews", cleanPreview && restored && stillThere && lone.readyAt.isEmpty,
              "a preview during a game starts clean: \(cleanPreview); the game's timer is back after it: \(restored && stillThere); "
              + "a preview's mark is gone in the next preview: \(lone.readyAt.isEmpty)")
    }

    /// Diagnostic: the skill to level next, from an order of OP.GG's shape (15 levels) and the points the game reports.
    static func skillOrderTest() {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        let order: [String] = "WQEQQRQWQWRWWEE".map { String($0) }
        func advice(_ q: Int, _ w: Int, _ e: Int, _ r: Int, level: Int, champion: String = "Ahri") -> SkillOrder.Advice? {
            SkillOrder.advice(order: order, levels: ["Q": q, "W": w, "E": e, "R": r], championLevel: level, championId: champion)
        }
        func text(_ advice: SkillOrder.Advice?) -> String {
            guard let advice else { return "nothing" }
            if !advice.now.isEmpty { return "level up \(advice.now.joined(separator: ", "))" }
            return "next \(advice.next ?? "-") at \(advice.nextLevel ?? 0)"
        }
        let waiting = advice(5, 3, 1, 2, level: 12)
        let onTrack = advice(5, 4, 1, 2, level: 12)
        let start = advice(0, 0, 0, 0, level: 2)
        let waitingOK: Bool = waiting?.now == ["W"] && waiting?.next == nil
        let onTrackOK: Bool = onTrack?.now.isEmpty == true && onTrack?.next == "W" && onTrack?.nextLevel == 13
        let startOK: Bool = start?.now == ["W", "Q"]
        check("skill order", waitingOK && onTrackOK && startOK,
              "a point waiting at 12: \(text(waiting)); all spent: \(text(onTrack)); two waiting at 2: \(text(start))")
        // Q, E, Q where the order says W, Q, E: the missing W comes first.
        let strayed = advice(2, 0, 1, 0, level: 3)
        check("skill order after straying", strayed?.next == "W" && strayed?.nextLevel == 4, text(strayed))
        // Elise starts with a point in R nobody spent; without allowing for it her first point would look spent.
        let elise = advice(0, 0, 0, 1, level: 1, champion: "Elise")
        let eliseSix = advice(3, 1, 1, 1, level: 6, champion: "Elise")
        check("skill order innate ultimate", elise?.now == ["W"] && eliseSix?.now == ["R"], "Elise at 1: \(text(elise)); at 6: \(text(eliseSix))")
        // Past the order (it ends at 15) the last points are forced, so nothing is said; nor without levels, or for Aphelios.
        let past = advice(5, 5, 3, 2, level: 16)
        let done = advice(5, 5, 5, 3, level: 18)
        let unreported = SkillOrder.advice(order: order, levels: nil, championLevel: 5, championId: "Ahri")
        let aphelios = advice(0, 0, 0, 0, level: 5, champion: "Aphelios")
        let quiet: Bool = past == nil && done == nil && unreported == nil && aphelios == nil
        check("skill order stays quiet", quiet, "at 16: \(text(past)), at 18: \(text(done)), no levels: \(text(unreported)), Aphelios: \(text(aphelios))")
        // A skill point from an elixir at level 9 (ten points spent at nine): from then on there is one more point
        // than levels. At 10 a point is waiting again, and it can't be the R the order has for level 11.
        func bonus(_ q: Int, _ w: Int, _ e: Int, _ r: Int, level: Int, surplus: Int) -> SkillOrder.Advice? {
            SkillOrder.advice(order: order, levels: ["Q": q, "W": w, "E": e, "R": r], championLevel: level, championId: "Ahri", bonusPoints: surplus)
        }
        let seen: Int = SkillOrder.surplus(levels: ["Q": 5, "W": 3, "E": 1, "R": 1], championLevel: 9, championId: "Ahri")
        let none: Int = SkillOrder.surplus(levels: ["Q": 5, "W": 2, "E": 1, "R": 1], championLevel: 9, championId: "Ahri")
        let eliseNone: Int = SkillOrder.surplus(levels: ["Q": 3, "W": 1, "E": 1, "R": 2], championLevel: 6, championId: "Elise")
        let unnoticed = bonus(5, 3, 1, 1, level: 10, surplus: 0)
        let waitingAtTen = bonus(5, 3, 1, 1, level: 10, surplus: seen)
        let spentAtTen = bonus(5, 4, 1, 1, level: 10, surplus: seen)
        let bonusOK: Bool = seen == 1 && none == 0 && eliseNone == 0 && unnoticed?.now.isEmpty == true
            && waitingAtTen?.now == ["W"] && spentAtTen?.next == "R" && spentAtTen?.nextLevel == 11
        check("skill order with a bonus point", bonusOK,
              "ten points at level 9 is \(seen) extra (nine is \(none)); at 10 without knowing: \(text(unnoticed)); knowing: \(text(waitingAtTen)); once spent: \(text(spentAtTen))")
        let rules: Bool = SkillOrder.allowed("R", rank: 1, level: 6) && !SkillOrder.allowed("R", rank: 2, level: 10) && SkillOrder.allowed("R", rank: 2, level: 11)
            && SkillOrder.allowed("Q", rank: 3, level: 5) && !SkillOrder.allowed("Q", rank: 3, level: 4) && !SkillOrder.allowed("Q", rank: 6, level: 18)
        check("skill ranks by level", rules, "R at 6, 11 and 16; another skill's third rank from level 5; no sixth rank: \(rules)")
    }

    /// Diagnostic: the Champions screen's list, from the lane meta fixture (mid: Ahri 1st, Yasuo 11th from 6th, Zed 15th
    /// from 14th; top: Darius).
    @MainActor
    static func tierListTest(_ lanes: [MetaPosition: [LaneMetaEntry]]) {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        let name: (Int) -> String? = { DataDragon.shared.champion($0)?.name }
        func names(_ sort: TierListSort, _ query: String, _ position: MetaPosition = .mid) -> [String] {
            TierList.rows(lanes, position: position, sort: sort, query: query, name: name).map { name($0.champion) ?? "?" }
        }
        let byTier: [String] = names(.tier, "")
        let byBan: [String] = names(.ban, "")
        let byPick: [String] = names(.pick, "")
        let tierOrder: [String] = ["Ahri", "Yasuo", "Zed"]
        let banOrder: [String] = ["Zed", "Yasuo", "Ahri"]
        let orderOK: Bool = byTier == tierOrder && byBan == banOrder && byPick == tierOrder
        check("tier list order", orderOK, "tier \(byTier), ban \(byBan), pick \(byPick)")
        let moves: [Int] = (lanes[.mid] ?? []).map { TierList.movement($0) ?? 0 }
        let expectedMoves: [Int] = [0, -5, -1]
        check("tier list movement", moves == expectedMoves, "\(moves) (Yasuo fell from 6th to 11th)")
        // A search covers every role: names that start with it first, then the most played.
        let everyRole: [String] = names(.tier, " A", .support)
        let darius: [String] = names(.tier, "dar")
        let nobody: [String] = names(.tier, "zzz")
        let expectedEveryRole: [String] = ["Ahri", "Yasuo", "Darius"]
        let punctuation: Bool = TierList.searchKey("Kai'Sa") == "kaisa" && TierList.searchKey("Nunu & Willump") == "nunuwillump"
        let searchOK: Bool = everyRole == expectedEveryRole && darius == ["Darius"] && nobody.isEmpty && punctuation
        check("tier list search", searchOK,
              "“a” from Support finds \(everyRole), “dar” from Mid finds \(darius), punctuation ignored: \(punctuation)")
        let ahri: Int = DataDragon.shared.champion(named: "Ahri")?.key ?? 0
        // Yasuo fell five places and Zed one; nobody climbed.
        let movers = TierList.movers(lanes[.mid] ?? [])
        let fallers: [String] = movers.down.map { name($0.champion) ?? "?" }
        check("tier list movers", movers.up.isEmpty && fallers == ["Yasuo", "Zed"], "up: none, down: \(fallers)")
        let roles: [MetaPosition] = TierList.roles(of: ahri, in: lanes).map(\.position)
        let rolesOK: Bool = roles == [MetaPosition.mid] && TierList.roles(of: -1, in: lanes).isEmpty
        check("tier list roles", rolesOK, "Ahri is listed in \(roles.map(\.label))")
    }

    /// Diagnostic: the queue-to-mode table.
    @MainActor
    static func modeTest() {
        for queue in [400, 420, 430, 440, 450, 480, 490, 700, 900, 1010, 1100, 1300, 1700, 1900, 2400] {
            let map = [450, 2400].contains(queue) ? 12 : queue == 1700 ? 30 : queue == 1100 ? 22 : 11
            let mode = GameMode(mapId: map, queueId: queue)
            print("queue \(queue) (map \(map)): \(mode.rawValue), metaMode \(mode.metaMode ?? "nil"), position \(mode.metaPositionArgument(.mid)), isRift \(mode.isRift), isAram \(mode.isAram), hasAugments \(mode.hasAugments)")
        }
    }

    /// Diagnostic: the preview's sample day in `SessionStore`, how it records, dedupes and saves (on a scratch store with its
    /// own file), and the sample duo partner. A preview must leave the real `session.json` alone.
    @MainActor
    static func sessionTest() {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        let realFile = SessionStore.defaultFileURL
        let realBefore = realFile.flatMap { try? Data(contentsOf: $0) }

        // The preview's sample day.
        let shared = SessionStore.shared
        let summary = shared.todaySummary
        let results = shared.today.map { $0.win ? "W" : "L" }.joined()
        check("sample day", shared.isDemo && summary.wins == 2 && summary.losses == 3 && summary.lp == -18 && summary.streak == -3 && results == "LLLWW",
              "\(summary.wins)W \(summary.losses)L, LP \(summary.lp.map(String.init) ?? "nil"), streak \(summary.streak), newest first \(results)")
        let older = shared.games.count - shared.today.count
        let oldest = shared.games.last.map { Int(Date().timeIntervalSince($0.endedAt) / 86400) } ?? 0
        check("sample history", older == 20 && (20...22).contains(oldest), "\(older) older games, the oldest \(oldest) days ago")

        // Recording, on a scratch store with its own file and no tilt reminder.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lanewise-session-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = SessionStore(fileURL: file, announcesGames: false)
        let now = Date()
        func game(_ id: Int, ago: TimeInterval = 15, win: Bool = true, lp: Int? = nil, remake: Bool = false) -> SessionStore.Game {
            SessionStore.Game(id: id, endedAt: now.addingTimeInterval(-ago), championId: 103, queueId: 420, win: win, remake: remake, lpDelta: lp,
                              kills: 5, deaths: 2, assists: 7, cs: 180, durationSec: 1800, visionScore: 20, damage: 18000)
        }
        check("starts empty", store.games.isEmpty && store.todaySummary.streak == 0 && store.todaySummary.lp == nil, "\(store.games.count) games")
        store.record(game(1, win: false))
        store.record(game(1, win: false))
        check("record dedupes", store.games.count == 1 && store.games[0].lpDelta == nil, "\(store.games.count) game after recording game 1 twice, LP \(store.games[0].lpDelta.map(String.init) ?? "nil")")
        store.record(game(1, win: false, lp: -17))
        check("record replaces nil LP", store.games.count == 1 && store.games[0].lpDelta == -17, "LP \(store.games[0].lpDelta.map(String.init) ?? "nil") after a later record with LP")
        store.record(game(1, win: false, lp: -30))
        check("record keeps the first LP", store.games[0].lpDelta == -17, "LP \(store.games[0].lpDelta.map(String.init) ?? "nil") after another record with a different LP")
        store.record(game(2, ago: 10, win: false))
        store.record(game(3, ago: 5, remake: true))
        store.record(game(4, ago: Date().timeIntervalSince(store.dayStart) + 3600, win: true, lp: 20))  // before today began
        check("order and today", store.games.map(\.id) == [3, 2, 1, 4] && store.today.map(\.id) == [2, 1],
              "all \(store.games.map(\.id)), today \(store.today.map(\.id)) (the remake and yesterday's game are left out)")
        let day = store.todaySummary
        check("today's summary", day.wins == 0 && day.losses == 2 && day.lp == -17 && day.streak == -2,
              "\(day.wins)W \(day.losses)L, LP \(day.lp.map(String.init) ?? "nil") (the unknown LP is left out), streak \(day.streak)")
        let reloaded = SessionStore(fileURL: file, announcesGames: false)
        check("saved to disk", reloaded.games.map(\.id) == store.games.map(\.id) && reloaded.games.first?.championId == 103,
              "\(reloaded.games.count) games read back from the file")
        // A file that isn't a list of games (here a truncated one) is moved aside, so the next save can't replace it.
        let temp = FileManager.default.temporaryDirectory
        let damaged = temp.appendingPathComponent("lanewise-session-test-damaged-\(UUID().uuidString).json")
        let wreck = Data(#"[{"id":1,"endedAt":"2026-10-"#.utf8)
        try? wreck.write(to: damaged)
        let recovered = SessionStore(fileURL: damaged, announcesGames: false)
        let startedEmpty = recovered.games.isEmpty
        recovered.record(game(5))
        let asides = ((try? FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(damaged.lastPathComponent + ".corrupt-") }
        let keptWreck = asides.first.flatMap { try? Data(contentsOf: $0) } == wreck
        let rewritten = SessionStore(fileURL: damaged, announcesGames: false).games.map(\.id) == [5]
        for url in asides + [damaged] { try? FileManager.default.removeItem(at: url) }
        check("damaged file kept", startedEmpty && asides.count == 1 && keptWreck && rewritten,
              "a truncated session.json gave an empty list, was moved to \(asides.first?.lastPathComponent.replacingOccurrences(of: damaged.lastPathComponent, with: "session.json") ?? "nowhere") with its \(wreck.count) bytes intact, and the next game was saved to a fresh file")
        let fileBefore = try? Data(contentsOf: file)
        store.loadDemo()
        store.record(game(99))
        let inDemo = store.games.count
        store.clearDemo()
        check("previews never persist", store.games.map(\.id) == [3, 2, 1, 4] && inDemo == 25 && (try? Data(contentsOf: file)) == fileBefore,
              "\(inDemo) sample games in the preview, the recording was ignored, \(store.games.count) real games back afterwards and the file untouched")
        for id in 100..<400 { store.record(game(id, ago: Double(id) * 60)) }
        check("capped", store.games.count == SessionStore.maxGames && store.games.first?.id == 3, "\(store.games.count) games kept of \(4 + 300) recorded, the newest first")

        // Today starts at 5 AM.
        let calendar = Calendar.current
        func start(hour: Int) -> String {
            let moment = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: hour, minute: 30))!
            let began = SessionStore.dayStart(at: moment)
            let parts = calendar.dateComponents([.day, .hour, .minute], from: began)
            return "\(parts.day ?? 0) \(parts.hour ?? 0):\(parts.minute ?? 0)"
        }
        check("day start", start(hour: 3) == "9 5:0" && start(hour: 5) == "10 5:0" && start(hour: 23) == "10 5:0", "3:30 AM on the 10th counts from the 9th at \(start(hour: 3)), 5:30 AM and 11:30 PM from the 10th at \(start(hour: 5))")

        // The sample duo partner: a friend, and on the sample player's team in some of the sample games.
        let friends = AccountStore.shared.friends ?? []
        var together = (games: 0, wins: 0)
        var teammates: [String: Int] = [:]
        for game in DemoData.history() {
            let mates = DemoData.gameDetail(for: game).players.filter { $0.teamId == game.me.teamId && $0.puuid != game.me.puuid }
            for mate in mates { teammates[mate.puuid ?? "-", default: 0] += 1 }
            if mates.contains(where: { $0.puuid == DemoData.duoPartnerPuuid }) {
                together.games += 1
                if game.me.win { together.wins += 1 }
            }
        }
        let others = teammates.filter { $0.key != DemoData.duoPartnerPuuid }.values
        let repeats = others.filter { $0 >= 2 }.count
        check("sample duo partner", friends == [DemoData.duoPartnerPuuid] && together.games == 8 && repeats >= 2,
              "friends \(friends.sorted()); \(DemoData.duoPartnerPuuid) on the sample player's team in \(together.games) of \(DemoData.history().count) games (\(together.wins) wins); \(repeats) other teammates in two games or more, \(others.filter { $0 == 1 }.count) in one")

        let realAfter = realFile.flatMap { try? Data(contentsOf: $0) }
        check("real session.json", realBefore == realAfter, realBefore == nil && realAfter == nil ? "none exists, and the preview didn't create one" : "unchanged by the preview")
    }

    /// Diagnostic: OP.GG answers; when it can't be reached, an answer kept on disk is used even past its six hours; and
    /// words where data should be are an error. Asks OP.GG one small question (Ahri's damage type).
    @MainActor
    static func opggTest() async {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        let tool = "lol_get_champion_analysis"
        let arguments: [String: OPArg] = ["game_mode": "ranked", "champion": "AHRI", "position": "mid"]
        let fields = ["data.damage_type"]
        let live = try? await OPGGClient.shared.call(tool: tool, arguments: arguments, fields: fields)
        check("OP.GG answers", live != nil, live.map { String(decoding: $0, as: UTF8.self) } ?? "no answer")

        // The same question through a client whose endpoint nothing listens on, with the kept answer made a day old.
        DiskCache.setAge(key: OPGGClient.cacheKey(tool: tool, arguments: arguments, fields: fields), to: 24 * 3600)
        let unreachable = OPGGClient(endpoint: URL(string: "https://127.0.0.1:9/mcp")!)
        let kept = try? await unreachable.call(tool: tool, arguments: arguments, fields: fields)
        check("kept answer during an outage", live != nil && kept == live, "the day-old answer on disk came back when OP.GG couldn't be reached: \(live != nil && kept == live)")
        var failed = false
        do {
            _ = try await unreachable.call(tool: tool, arguments: ["game_mode": "ranked", "champion": "NOBODY", "position": "mid"], fields: fields)
        } catch {
            failed = true
        }
        check("no answer without one kept", failed, "a question that was never answered still fails")

        let odd = ["No data available", "null", "1e999", "class Data: x\n\nData(1e999)"].map { (try? OPGGClient.payload(text: $0)) == nil }
        let fine = (try? OPGGClient.payload(text: "class Data: x\n\nData(5)")).map { String(decoding: $0, as: UTF8.self) }
        check("not a payload", odd == [true, true, true, true] && fine == #"{"x":5}"#,
              "a sentence, null and an out-of-range number are errors (\(odd)); a well-formed answer still reads: \(fine ?? "nil")")
    }

    /// Diagnostic: the static data just loaded was kept on disk, and loads again from there alone, as at a login
    /// before the network is up.
    @MainActor
    static func staticDataTest() async {
        let live = DataDragon.shared
        let kept = DataDragon(offline: true)
        await kept.load()
        let same = kept.version == live.version && kept.champions == live.champions && kept.items == live.items
            && kept.runes == live.runes && kept.runeTrees == live.runeTrees && kept.spellsByKey == live.spellsByKey
        let ok = !live.champions.isEmpty && same && kept.champion(named: "Lee Sin")?.key == 64
        print("\(ok ? "ok  " : "FAIL") static data kept on disk: patch \(kept.version) read back without the CDN: \(kept.champions.count) champions, "
              + "\(kept.items.count) items, \(kept.runes.count) runes, \(kept.spellsByKey.count) spells (the same as loaded: \(same))")
    }

    /// Diagnostic: the sample payloads in `Fixtures` decode, and the preview's event log is filled.
    /// The `in-game hotkeys` and `settings` lines read this Mac (global hotkeys another app may hold,
    /// the saved panel list), so a FAIL there alone is not necessarily a regression.
    @MainActor
    static func decodeTest() {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }
        let decoder = JSONDecoder()

        // Live Client: events decode one by one, and new fields are optional.
        if let live = try? decoder.decode(LiveGameData.self, from: Data(Fixtures.allGameData.utf8)) {
            let events = live.events?.events ?? []
            let kept = events.compactMap(\.value)
            check("allgamedata", kept.count == 5 && events.count == 6, "\(kept.count) of \(events.count) events kept, names \(kept.map(\.name).joined(separator: ","))")
            let runes = live.allPlayers.compactMap(\.runes)
            check("runes", runes.count == 2 && runes.first?.keystone?.id == 8112, "\(runes.count) players with runes, first keystone \(runes.first?.keystone?.id ?? 0)")
            let me = live.allPlayers.first
            let names = ["Moonlit Fox", "Moonlit Fox#NA1", "moonlit fox"].map { me?.matches(name: $0) ?? false }
            check("player names", names == [true, true, true] && me?.matches(name: "Windwall") == false, "\(names)")
            check("fields", live.gameData?.mapNumber == 11 && live.activePlayer?.level == 12 && live.activePlayer?.currentGold == 850.5,
                  "mapNumber \(live.gameData?.mapNumber ?? 0), level \(live.activePlayer?.level ?? 0), gold \(live.activePlayer?.currentGold ?? 0)")
            let abilityLevels: [String: Int] = live.activePlayer?.abilityLevels ?? [:]
            let expectedLevels: [String: Int] = ["Q": 5, "W": 3, "E": 1, "R": 2]
            check("ability levels", abilityLevels == expectedLevels, "\(abilityLevels.sorted { $0.key < $1.key }.map { "\($0.key)\($0.value)" }.joined(separator: " ")) (the passive has no level)")
            let dragon = kept.first { $0.name == "DragonKill" }
            let turret = kept.first { $0.name == "TurretKilled" }
            check("event fields", dragon?.stolen == false && dragon?.dragonType == "Fire" && turret?.structure == "Turret_T2_C_05_A",
                  "dragon \(dragon?.dragonType ?? "-"), turret \(turret?.structure ?? "-")")
        } else {
            check("allgamedata", false, "did not decode")
        }
        if let live = try? decoder.decode(LiveGameData.self, from: Data(Fixtures.allGameDataWithoutEvents.utf8)) {
            check("no events or runes", live.events == nil && live.allPlayers.first?.runes == nil, "decoded \(live.allPlayers.count) player, events nil: \(live.events == nil)")
        } else {
            check("no events or runes", false, "did not decode")
        }
        // Events or runes of the wrong type read as empty; the snapshot still decodes.
        let plainPlayer = #"{"championName": "Annie", "team": "ORDER", "items": [], "scores": {}, "runes": "none"}"#
        let halfPlayer = #"{"championName": "Ahri", "team": "CHAOS", "items": [], "scores": {}, "runes": {"keystone": "8112", "primaryRuneTree": {"id": 8100}}}"#
        var oddShapes = 0
        for events in [#""none""#, #"{"Events": 5}"#, "[]"] {
            let json = #"{"allPlayers": [\#(plainPlayer), \#(halfPlayer)], "events": \#(events), "gameData": {"gameTime": 5.0}}"#
            if let live = try? decoder.decode(LiveGameData.self, from: Data(json.utf8)), live.allPlayers.count == 2,
               (live.events?.events ?? []).isEmpty, live.allPlayers[1].runes?.keystone == nil,
               live.allPlayers[1].runes?.primaryRuneTree?.id == 8100 {
                oddShapes += 1
            }
        }
        check("odd shapes", oddShapes == 3, "\(oddShapes) of 3 payloads with misshapen events or runes still decoded")
        // The newer fields read as missing when they have the wrong type; the older ones still decode.
        let oddFields = #"""
        {"activePlayer": {"riotId": "A#1", "riotIdGameName": 5, "level": "12", "currentGold": "lots",
                          "abilities": {"Q": {"abilityLevel": 2}, "W": {"abilityLevel": "one"}, "E": 3, "R": {"abilityLevel": 0}}},
         "allPlayers": [{"championName": "Ahri", "team": "ORDER", "items": [], "scores": {}, "riotIdGameName": ["x"], "runes": 5}],
         "events": 7, "gameData": {"gameMode": "CLASSIC", "gameTime": 5.0, "mapNumber": "eleven"}}
        """#
        if let live = try? decoder.decode(LiveGameData.self, from: Data(oddFields.utf8)) {
            let player = live.allPlayers.first
            let missing = live.activePlayer?.riotIdGameName == nil && live.activePlayer?.level == nil && live.activePlayer?.currentGold == nil
                && live.activePlayer?.abilityLevels == nil
                && live.gameData?.mapNumber == nil && player?.riotIdGameName == nil && player?.runes?.keystone == nil && (live.events?.events ?? []).isEmpty
            check("odd field types", missing && live.activePlayer?.riotId == "A#1" && live.gameData?.gameTime == 5.0 && player?.championName == "Ahri",
                  "level, gold, ability levels (two of four were readable), map number, game name and events read as missing and the runes as empty; riotId \(live.activePlayer?.riotId ?? "-"), time \(live.gameData?.gameTime ?? 0)")
        } else {
            check("odd field types", false, "did not decode")
        }
        skillOrderTest()
        spellTimerChatTest()
        playerDataTest()
        overlayWindowTest()
        lpHistoryTest()
        lobbyPasteTest()
        tftTest()
        // The first release's fields are still required: a player without a team fails the snapshot, as before.
        check("required fields", (try? decoder.decode(LiveGameData.self, from: Data(#"{"allPlayers": [{"championName": "Ahri", "items": [], "scores": {}}]}"#.utf8))) == nil,
              "a player without a team is rejected")

        // OP.GG.
        if let matchup = MetaStore.parseMatchup(Data(Fixtures.matchupGuide.utf8), my: 103, opponent: 157, position: .mid) {
            let rate = matchup.headToHeadWinRate.map { String(format: "%.1f%%", $0 * 100) } ?? "nil"
            check("matchup guide", rate == "52.4%" && matchup.headToHeadGames == 1266,
                  "head-to-head \(rate) over \(matchup.headToHeadGames ?? 0) games, lane \(matchup.laneAdvantage), solo kills \(matchup.soloKillAdvantage), style \(matchup.playStyle ?? "-"), keystone \(matchup.runes?.keystone ?? 0), \(matchup.core.count) core builds, max order \(matchup.skillMaxOrder.joined())")
            // The full table feeds the pick board; a repeated row keeps its larger sample.
            check("matchup counters", matchup.counters.count == 2 && matchup.counters[157]?.play == 1266 && matchup.counters[517]?.win == 797,
                  "\(matchup.counters.count) champions, Yasuo \(matchup.counters[157]?.win ?? 0) of \(matchup.counters[157]?.play ?? 0)")
        } else {
            check("matchup guide", false, "did not decode")
        }
        if let data = try? OPGGClient.payload(text: Fixtures.augments), let augments = try? MetaStore.parseAugments(data) {
            check("augments", augments.count == 2 && augments.first?.name == "Outlaw's Grit" && augments.compactMap(\.tier) == [3, 4],
                  "\(augments.count) of 4 augments (the one without a name and the one nobody took are dropped), tiers \(augments.compactMap(\.tier)), first performance \(augments.first?.performance ?? 0), tags stripped: \(augments.first?.desc?.contains("<") == false)")
        } else {
            check("augments", false, "did not decode")
        }
        if let data = try? OPGGClient.payload(text: Fixtures.laneMeta), let lanes = MetaStore.parseLaneMeta(data) {
            let mid = lanes[.mid] ?? []
            check("lane meta", (lanes[.top]?.count ?? 0) == 1 && mid.count == 3,
                  "top \(lanes[.top]?.count ?? 0), mid \(mid.count), Ahri tier \(mid.first?.tier ?? 0) role rate \(mid.first?.roleRate ?? 0), rip champions \(mid.filter(\.isRip).count)")
            tierListTest(lanes)
        } else {
            check("lane meta", false, "did not decode")
        }
        // The champion analysis now asks for `data.last_items`, which reads as `ChampionMeta.lateItems`.
        let snake = JSONDecoder()
        snake.keyDecodingStrategy = .convertFromSnakeCase
        if let data = try? OPGGClient.payload(text: Fixtures.analysisLateItems),
           let analysis = try? snake.decode(OPResponse.self, from: data).data {
            let meta = ChampionMeta(analysis)
            let late = meta.lateItems
            check("late items", late.map(\.items) == [[3118], [4645], [3100]] && late.first?.play == 8332 && late.first?.win == 4277
                    && meta.core?.items == [3118, 4645, 3157] && meta.fourth.count == 3,
                  "\(late.count) late items: " + late.map { "\($0.items.first ?? 0) in \($0.play ?? 0) games (\(Format.percent($0.winRate)) win)" }.joined(separator: ", ")
                    + "; core and fourth items still read: \(meta.core?.items.count ?? 0) and \(meta.fourth.count)")
        } else {
            check("late items", false, "did not decode")
        }

        // The champion page's "Best against" and "Best partners": the champions it beats, best first, and its
        // partners in the four other roles, each role's best first. Its own role isn't in the answer.
        if let data = try? OPGGClient.payload(text: Fixtures.analysisPartners),
           let analysis = try? snake.decode(OPResponse.self, from: data).data {
            let meta = ChampionMeta(analysis)
            let beaten: [Int] = meta.strongAgainst.compactMap(\.championId)
            let roles = meta.synergies?.byRole ?? []
            let roleNames: [String] = roles.map(\.role.rawValue)
            let jungle: [Int] = roles.first { $0.role == .jungle }?.partners.compactMap(\.synergyChampionId) ?? []
            let beatenRight = beaten == [54, 901, 81] && meta.strongAgainst.first?.play == 511
            let rolesRight = roleNames == ["top", "jungle", "adc", "support"] && jungle == [59, 950, 62]
            check("best against and partners", beatenRight && rolesRight && meta.totalGames == 321_285 && meta.hardestMatchups.isEmpty,
                  "beats \(meta.strongAgainst.map { "\($0.championName ?? "?") \(Format.percent($0.myWinRate))" }.joined(separator: ", ")); "
                    + "partners in \(roleNames.joined(separator: ", ")), jungle best first \(jungle); \(meta.totalGames ?? 0) games in all")
        } else {
            check("best against and partners", false, "did not decode")
        }

        // Build tiers: which group of ranks each rank reads, and what is tried when that has too few games.
        func ranked(_ tier: String) -> RankInfo { RankInfo(tier: tier, division: "I", leaguePoints: 0, wins: 0, losses: 0) }
        let tiers = ["IRON", "GOLD", "EMERALD", "DIAMOND", "MASTER", "GRANDMASTER", "CHALLENGER", "NONE"]
            .map { BuildTier.filter(for: .mine, rank: ranked($0), lastKnownTier: nil) ?? "nil" }
        let fromMemory = BuildTier.filter(for: .mine, rank: nil, lastKnownTier: "DIAMOND")
        let fixed = [BuildTier.filter(for: .emeraldPlus, rank: ranked("GOLD"), lastKnownTier: nil), BuildTier.filter(for: .all, rank: ranked("GOLD"), lastKnownTier: nil)]
        check("build tiers", tiers == ["iron", "gold", "emerald", "diamond_plus", "master_plus", "master_plus", "master_plus", "all"]
                && fromMemory == "diamond_plus" && BuildTier.filter(for: .mine, rank: nil, lastKnownTier: nil) == "all"
                && fixed.first! == nil && fixed.last! == "all",
              "\(tiers.joined(separator: ",")); last known Diamond: \(fromMemory ?? "nil")")
        let wider = [nil, "gold", "emerald", "diamond_plus", "master_plus", "all"].map { BuildTier.broaderFilters(than: $0).joined(separator: ">") }
        check("wider tiers", wider == ["all", "all", "emerald_plus>all", "emerald_plus>all", "emerald_plus>all", ""], "\(wider.map { $0.isEmpty ? "-" : $0 })")
        let labels = [nil, "gold", "emerald_plus", "diamond_plus", "master_plus", "all"].map { BuildTier.label($0) }
        check("tier labels", labels == ["Emerald+", "Gold", "Emerald+", "Diamond+", "Master+", "All ranks"], labels.joined(separator: ", "))
        let offRift = [GameMode.aram, .aramMayhem, .urf, .nexusBlitz].map { BuildTier.filter(in: $0) ?? "nil" }
        check("tier outside the Rift", offRift == ["all", "all", "all", "all"], offRift.joined(separator: ","))
        // Other players' champions: OP.GG's default sample in one request, in entries apart from the player's own.
        let others = [GameMode.summonersRift, .flex, .aram, .aramMayhem, .urf].map { BuildTier.filter(in: $0, sample: .other) ?? "nil" }
        check("tier for other players' champions", others == ["nil", "nil", "all", "all", "all"]
                && MetaStore.championKey(103, .mid, .summonersRift, sample: .other) != MetaStore.championKey(103, .mid, .summonersRift),
              others.joined(separator: ","))

        // OP.GG names champions by display name in UPPER_SNAKE_CASE; its matchup guide and leaderboard reject asset ids (LEESIN, MONKEYKING).
        let dragon = DataDragon.shared
        let opggNames = ["Lee Sin", "Wukong", "Nunu & Willump", "Dr. Mundo", "Kai'Sa", "Jarvan IV", "Ahri"].map { dragon.champion(named: $0)?.opggName ?? "?" }
        let plainNames = dragon.champions.values.allSatisfy { info in
            !info.opggName.isEmpty && info.opggName.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
        }
        check("OP.GG champion names", opggNames == ["LEE_SIN", "WUKONG", "NUNU_WILLUMP", "DR_MUNDO", "KAISA", "JARVAN_IV", "AHRI"] && plainNames,
              opggNames.joined(separator: ", ") + "; all \(dragon.champions.count) names are letters, digits and underscores: \(plainNames)")

        // Damage types where the class tags mislead: an AP assassin doesn't add physical damage.
        func championKey(_ name: String) -> Int { dragon.champion(named: name)?.key ?? 0 }
        let physicalTeam = TeamComposition(champions: ["Zed", "Talon", "Jinx"].map(championKey), damageTypes: [:])
        let fizzReasons = physicalTeam.fit(adding: championKey("Fizz")).1
        let magicTeam = TeamComposition(champions: ["Fizz", "Akali", "Gwen", "Teemo"].map(championKey), damageTypes: [:])
        check("damage type estimates", fizzReasons.contains("Adds magic damage") && magicTeam.apShare == 1 && physicalTeam.adShare == 1
                && TeamComposition.estimatedType(tags: ["Assassin", "Fighter"]) == .ad,
              "Fizz next to three AD champions: \(fizzReasons.joined(separator: ", ")); Fizz, Akali, Gwen and Teemo are \(Format.percent(magicTeam.apShare)) magic damage")

        // Teamfight Tactics isn't League: its map or queue makes a mode of its own, with no builds.
        let tftModes = [GameMode(mapId: 22, queueId: 1100), GameMode(mapId: 22, queueId: nil), GameMode(mapId: nil, queueId: 1090), GameMode(mapId: 11, queueId: 420)]
        check("Teamfight Tactics", tftModes == [.tft, .tft, .tft, .summonersRift] && GameMode.tft.metaMode == nil && !GameMode.tft.isRift && !GameMode.tft.showsGold,
              tftModes.map(\.rawValue).joined(separator: ", "))

        // Lane prediction: with all five picks in, the last enemy takes the last lane even when the lane meta lists no rate for it.
        let rates: [Int: [MetaPosition: Double]] = [1: [.top: 0.9], 2: [.jungle: 0.9], 3: [.adc: 0.9], 4: [.support: 0.9], 5: [.top: 0.2]]
        func picks(_ keys: [Int]) -> [(champion: Int, position: MetaPosition?)] { keys.map { (champion: $0, position: nil) } }
        let five = LanePrediction.assign(enemies: picks([1, 2, 3, 4, 5]), roleRates: rates, fallback: [:])
        let four = LanePrediction.assign(enemies: picks([1, 2, 3, 5]), roleRates: rates, fallback: [:])
        check("lane prediction by elimination", five[5] == .mid && five[1] == .top && five[4] == .support && four[5] == nil && four[1] == .top,
              "five picks: " + five.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.rawValue)" }.joined(separator: ", ") + "; four picks leave 5 \(four[5]?.rawValue ?? "unassigned")")

        // Division numbers on the top-players rows are Roman, like every other rank.
        let board = #"{"leaderboard": [{"rank": 1, "summoner": {"game_name": "A", "tagline": "1", "league_stats": [{"game_type": "SOLORANKED", "tier_info": {"tier": "DIAMOND", "division": 1, "lp": 75}}]}}]}"#
        let tierText = ProBuildsStore.parseLeaderboard(Data(board.utf8)).first?.tier
        check("top players' rank text", tierText == "Diamond I · 75 LP", tierText ?? "nil")

        // First blood is announced next to its kill; either order gives one entry.
        let kill = #"{"EventID": 1, "EventName": "ChampionKill", "EventTime": 100.0, "KillerName": "A", "VictimName": "B"}"#
        let blood = #"{"EventID": 2, "EventName": "FirstBlood", "EventTime": 100.0, "Recipient": "A"}"#
        let reversedKill = kill.replacingOccurrences(of: "\"EventID\": 1", with: "\"EventID\": 2")
        let reversedBlood = blood.replacingOccurrences(of: "\"EventID\": 2", with: "\"EventID\": 1")
        for (name, feed) in [("kill, then first blood", [kill, blood]), ("first blood, then kill", [reversedBlood, reversedKill])] {
            let json = #"{"allPlayers": [], "events": {"Events": [\#(feed.joined(separator: ","))]}, "gameData": {"gameTime": 101.0}}"#
            let log = LiveEventLog()
            if let live = try? decoder.decode(LiveGameData.self, from: Data(json.utf8)) {
                log.ingest(live, gameId: 99, me: nil, opponent: nil, allyIsBlue: true)
                check("first blood: \(name)", log.entries.count == 1 && log.entries.first?.kind == .firstBlood, "\(log.entries.map(\.kind.rawValue))")
            } else {
                check("first blood: \(name)", false, "did not decode")
            }
        }

        // The preview's event log: one entry per event, first blood folded into its kill.
        let log = LiveEventLog.shared
        let before = log.entries.count
        let kinds = log.entries.map(\.kind.rawValue).joined(separator: ",")
        check("In-Game Preview events", GameMonitor.shared.status == .demo && before == 8, "\(before) entries (\(kinds))")
        log.addBookmark()
        check("bookmark", log.entries.count == before + 1 && log.entries.last { $0.kind == .bookmark }?.source == .manual, "\(log.entries.count) entries after a bookmark")
        if let id = log.entries.first(where: { $0.kind == .bookmark })?.id { log.unmark(id) }
        check("unmark", log.entries.count == before, "\(log.entries.count) entries after removing it")
        let before2 = log.entries.count
        if let live = GameMonitor.shared.live { log.ingest(live, gameId: 1, me: GameMonitor.shared.activeLivePlayer, opponent: GameMonitor.shared.laneOpponentLive, allyIsBlue: true) }
        check("same events again", log.entries.count == before2, "\(log.entries.count) entries after ingesting the same snapshot")
        // A preview started in the middle of a real game takes the shared log over; the real one (bookmark included) is set aside and comes back.
        log.addBookmark()
        let kept = log.entries
        log.setAside()
        log.reset(gameId: 1)
        let wiped = log.entries.isEmpty
        log.putBack()
        check("log kept through a preview", wiped && log.entries == kept && log.entries.contains { $0.kind == .bookmark },
              "\(kept.count) entries (a bookmark among them) set aside, \(wiped ? "none" : "some") left for the preview, \(log.entries.count) back afterwards")
        if let id = log.entries.first(where: { $0.kind == .bookmark })?.id { log.unmark(id) }

        // Hotkeys are system-wide, so they exist only while a game is on.
        let settings = AppSettings.shared
        let hotkeys = HotKeys.shared
        hotkeys.setInGameHotkeys(true)
        let held = hotkeys.inGameHotkeyCount
        hotkeys.setInGameHotkeys(false)
        let expected = (settings.bookmarkHotkey ? 1 : 0) + (settings.objectiveHotkeys ? 2 : 0) + (settings.spellTimerHotkey ? 1 : 0)
        let registered = held == expected && hotkeys.inGameHotkeyCount == 0
        check("in-game hotkeys", registered,
              "\(held) of \(expected) registered during a game, \(hotkeys.inGameHotkeyCount) after it" + (registered ? "" : " (another app may hold ⌃⇧B/C/D/N)"))
        hotkeyBindingTest()
        itemAlertTest()

        // Settings: the migration to version 4 adds the Objectives tile and leaves Augments off.
        let version = UserDefaults.standard.integer(forKey: "settingsVersion")
        let migrated = version == 4 && settings.enabledPanels.contains(.objectives) && !settings.enabledPanels.contains(.augments)
        check("settings", migrated,
              (migrated ? "" : "(reads this Mac's saved panels: Objectives on and Augments off unless you changed them) ")
              + "settingsVersion \(version), panels \(settings.enabledPanels.map(\.rawValue).sorted().joined(separator: ",")), builds from \(settings.buildTier.rawValue)")

        // Last, because it walks the preview out of its game: the teams of a game that ended stay up until the next
        // champ select starts, and not a moment into it.
        let monitor = GameMonitor.shared
        let duringGame: Bool = monitor.lobby != nil
        monitor.previewPhase(.endOfGame)
        monitor.previewPhase(.lobby)
        monitor.previewPhase(.matchmaking)
        let afterGame: Bool = monitor.lobby != nil && monitor.screen == .game
        monitor.previewPhase(.champSelect)
        let nextDraft: Bool = monitor.lobby == nil && monitor.screen != .game
        check("last game's teams", duringGame && afterGame && nextDraft,
              "kept after the game and in the queue: \(afterGame); gone when the next champ select starts: \(nextDraft)")
    }

    /// Diagnostic: what the League client does and doesn't say about other players, and which rune pages are Lanewise's.
    @MainActor
    static func playerDataTest() {
        func check(_ name: String, _ ok: Bool, _ detail: String) { print("\(ok ? "ok  " : "FAIL") \(name): \(detail)") }

        // The client sends another player's ranked wins and 0 for their losses: that is no 100% win rate.
        let theirs = RankInfo(tier: "EMERALD", division: "II", leaguePoints: 41, wins: 120, losses: 0)
        let mine = RankInfo(tier: "EMERALD", division: "IV", leaguePoints: 87, wins: 61, losses: 55)
        let fresh = RankInfo(tier: "", division: "", leaguePoints: 0, wins: 0, losses: 0)
        let rateOK: Bool = theirs.winrate == nil && !theirs.lossesKnown && mine.lossesKnown && fresh.lossesKnown && fresh.winrate == nil
            && Format.percent(mine.winrate) == "53%"
        check("ranked losses not reported", rateOK,
              "120 wins and no losses reads as \(Format.percent(theirs.winrate)), 61 and 55 as \(Format.percent(mine.winrate))")

        // A low-level account that keeps winning is still noted: by its recent games when the season's losses are hidden.
        func match(_ index: Int, win: Bool) -> MatchSummary {
            MatchSummary(gameId: index, teamId: 100, championId: 103, win: win, kills: 5, deaths: 3, assists: 4, cs: 180,
                         durationSeconds: 1800, queueId: 420, mapId: 11, createdAt: Date().addingTimeInterval(Double(-index) * 3600),
                         endedInRemake: false)
        }
        func insight(level: Int, wins: Int, of games: Int, loaded: Bool = true) -> PlayerInsight {
            let summoner = LCUSummoner(puuid: "p", gameName: "A", tagLine: "1", summonerLevel: level, profileIconId: 1)
            let matches: [MatchSummary] = (0..<games).map { match($0, win: $0 < wins) }
            let profile = PlayerProfile(puuid: "p", summoner: summoner, solo: theirs, flex: nil, matches: matches, mastery: nil,
                                        historyLoaded: loaded)
            return PlayerInsight(profile: profile, championId: nil, mapId: 11)
        }
        func smurf(_ insight: PlayerInsight) -> Bool { insight.tags.contains { $0.text == "Possible smurf" } }
        let smurfOK: Bool = smurf(insight(level: 41, wins: 15, of: 20)) && !smurf(insight(level: 41, wins: 10, of: 20))
            && !smurf(insight(level: 300, wins: 15, of: 20)) && !smurf(insight(level: 41, wins: 0, of: 0))
        check("possible smurf without a season record", smurfOK, "level 41 winning 15 of the last 20 is noted; 10 of 20, level 300, and no history are not")

        // A history the client didn't send is told apart from a player with no games, and filled in when it arrives.
        let missing: PlayerProfile = insight(level: 41, wins: 0, of: 0, loaded: false).profile
        let arrived: PlayerProfile = missing.withHistory([match(1, win: true)])
        let waits: [Int] = GameMonitor.profileRetryWaits
        check("match history that failed to load", !missing.historyLoaded && arrived.historyLoaded && arrived.matches.count == 1
              && arrived.solo == missing.solo && waits.first == 0 && waits.count >= 3,
              "kept as not loaded and asked for again after \(waits.dropFirst().map(String.init).joined(separator: ", ")) s; \(arrived.matches.count) game once it arrives")

        func page(_ id: Int, _ name: String?, deletable: Bool? = true) -> LCUPerkPage { LCUPerkPage(id: id, name: name, isEditable: deletable, isDeletable: deletable) }

        // The same for the ranks: no answer is not "Unranked", it is asked for again, and a history that arrives
        // first doesn't mark the ranks as loaded.
        let summonerB = LCUSummoner(puuid: "q", gameName: "B", tagLine: "2", summonerLevel: 120, profileIconId: 1)
        let rankless = PlayerProfile(puuid: "q", summoner: summonerB, solo: nil, flex: nil, matches: [], mastery: nil,
                                     historyLoaded: false, rankLoaded: false)
        let historyFirst: PlayerProfile = rankless.withHistory([match(2, win: false)])
        let ranked: PlayerProfile = historyFirst.withRanks(solo: theirs, flex: nil)
        check("rank that failed to load", !rankless.isComplete && historyFirst.historyLoaded && !historyFirst.rankLoaded && !historyFirst.isComplete
              && ranked.isComplete && ranked.solo == theirs && ranked.matches.count == 1,
              "no ranks and no history: asked again; history alone doesn't finish it: \(!historyFirst.isComplete); with the ranks it does: \(ranked.isComplete)")

        // Season win rates from OP.GG (off unless turned on): OP.GG's wins and losses stand in only where the client
        // gave no losses, and only when they can be this season's.
        func opgg(_ wins: Int, _ losses: Int) -> RankInfo { RankInfo(tier: "PLATINUM", division: "I", leaguePoints: 5, wins: wins, losses: losses) }
        let merged: RankInfo? = theirs.withSeasonRecord(from: opgg(118, 101))
        let lastSeason: RankInfo? = theirs.withSeasonRecord(from: opgg(200, 180))
        let farBehind: RankInfo? = theirs.withSeasonRecord(from: opgg(40, 30))
        let noLosses: RankInfo? = theirs.withSeasonRecord(from: opgg(110, 0))
        let ownRecord: RankInfo? = mine.withSeasonRecord(from: opgg(60, 50))
        let seasonOK: Bool = merged?.wins == 118 && merged?.losses == 101 && merged?.tier == "EMERALD" && merged?.division == "II"
            && Format.percent(merged?.winrate) == "54%" && lastSeason == nil && farBehind == nil && noLosses == nil && ownRecord == nil
        let needsRecord: Bool = GameMonitor.lacksSeasonRecord(ranked) && !GameMonitor.lacksSeasonRecord(rankless)
        let seasonOff: Bool = UserDefaults.standard.object(forKey: "seasonRecordsFromOPGG") != nil || !AppSettings.shared.seasonRecordsFromOPGG
        check("season record from OP.GG", seasonOK && needsRecord && seasonOff,
              "118 and 101 on OP.GG for the client's 120 wins: \(Format.percent(merged?.winrate)) at the client's rank; more wins than the client counts, under half of them, no losses, or your own record: not used; off until you turn it on: \(seasonOff)")

        // What Copy Diagnostics says about loading a game's players and about a rune import: counts, no names.
        var tally = ProfileLoadTally()
        tally.add(first: ranked, last: ranked, isMe: false)
        tally.add(first: rankless, last: ranked, isMe: false)
        tally.add(first: rankless, last: historyFirst, isMe: false)
        tally.add(first: nil, last: nil, isMe: false)
        let own = PlayerProfile(puuid: "me", summoner: summonerB, solo: mine, flex: nil, matches: [], mastery: nil)
        tally.add(first: own, last: own, isMe: true)
        let tallyOK: Bool = tally.asked == 5 && tally.failed == 1 && tally.rankLate == 1 && tally.rankMissing == 1 && tally.historyLate == 2
            && tally.historyMissing == 0 && tally.othersRanked == 2 && tally.othersWithLosses == 0 && tally.ownLossesReported == true
        let log = ActivityLog(defaults: nil)
        for index in 0..<(ActivityLog.limit + 5) { log.record("line \(index)") }
        let kept: [String] = log.all
        let logOK: Bool = kept.count == ActivityLog.limit && kept.first?.hasSuffix("line 5") == true && kept.last?.hasSuffix("line \(ActivityLog.limit + 4)") == true
            && DiagnosticsReport.activity([]).contains("none recorded") && DiagnosticsReport.activity(kept).contains("line 5")
        let census: String = RunePageWriter.census([page(1, "Lanewise: Ahri"), page(2, "My Karthus"), page(50, "Preset", deletable: false)], own: 1)
        // An error's text goes in without the champion a page is named for and without ids.
        let notSelected: String = RunePageWriter.WriteError.notSelected("Lanewise: Ahri").localizedDescription
        let scrubbed: String = ActivityLog.scrub("Runes: \(notSelected) · Items: HTTP 404: no sets for 2874650917", champion: "Ahri")
        let scrubOK: Bool = !scrubbed.contains("Ahri") && scrubbed.contains("Lanewise: <champion>") && !scrubbed.contains("2874650917")
            && scrubbed.contains("HTTP 404") && ActivityLog.scrub(String(repeating: "x", count: 400)).count == 241
        check("diagnostics log", tallyOK && logOK && scrubOK && census == "3 pages (1 Lanewise's, 1 yours, 1 presets)" && SeasonLookupTally(asked: 9, used: 7, notUsable: 1, failed: 1).summary.contains("9 asked, 7 used"),
              "\(tally.summary) | the last \(kept.count) lines are kept | \(census)")

        // Another account signs in on this Mac: nothing of the last one is kept while the new answers are awaited, and
        // its games stay out of this account's calendar.
        let accounts = AccountStore()
        accounts.loadDemo()
        let firstSignIn: Bool = !accounts.adopt(account: "a") && accounts.soloRank != nil
        let sameAgain: Bool = !accounts.adopt(account: "a") && accounts.soloRank != nil
        let switched: Bool = accounts.adopt(account: "b") && accounts.soloRank == nil
        let noon = Date(timeIntervalSince1970: 1_800_000_900)
        func played(_ id: Int, by puuid: String?) -> SessionStore.Game {
            SessionStore.Game(id: id, endedAt: noon.addingTimeInterval(-60), championId: 103, queueId: 420, win: true, remake: false, lpDelta: 20,
                              kills: 0, deaths: 0, assists: 0, cs: 0, durationSec: 1800, visionScore: nil, damage: nil, puuid: puuid)
        }
        let logged: [SessionStore.Game] = [played(1, by: "a"), played(2, by: "b"), played(3, by: nil)]
        let thisAccount = WinCalendar(history: [], session: logged.filter { $0.belongs(to: "a") }, now: noon)
        let dayGames: Int = thisAccount.tally(thisAccount.today)?.games ?? 0
        check("another account on this Mac", firstSignIn && sameAgain && switched && dayGames == 2,
              "the last account's rank is dropped when another signs in: \(switched); the calendar counts this account's games and the ones logged before accounts were kept: \(dayGames) of \(logged.count)")

        // Rune pages: every page named for Lanewise is replaced, whichever account's saved id this Mac holds; a preset
        // page and the player's own pages never are.
        let pages: [LCUPerkPage] = [page(1, "Lanewise: Ahri"), page(2, "My Karthus"), page(3, "Lanewise: Zed pro"), page(4, "Recall: Lux"),
                                    page(5, "Recall: Jinx"), page(6, "Lanewise: preset", deletable: false), page(7, nil)]
        let other: [Int] = RunePageWriter.ownPages(pages, savedID: 999).map(\.id)
        let legacy: [Int] = RunePageWriter.ownPages(pages, savedID: 4).map(\.id)
        let yours: [LCUPerkPage] = [page(50, "Precision preset", deletable: false), page(2, "My Karthus"), page(8, "lanewise ahri")]
        let ownOnly: [Int] = RunePageWriter.ownPages(yours, savedID: 2).map(\.id)
        check("rune pages that are Lanewise's", other == [1, 3] && legacy == [1, 3, 4] && ownOnly.isEmpty,
              "with another account's id saved: pages \(other); with the old name's id saved: \(legacy); your own pages: \(ownOnly.count)")

        // No free slot and the player allows it: the selected page makes way, or the first of theirs when a preset
        // (which can't be removed) is selected. Presets alone leave nothing to take.
        let selectedOwn: Int? = RunePageWriter.pageToTakeOver(yours, selectedID: 8)?.id
        let selectedPreset: Int? = RunePageWriter.pageToTakeOver(yours, selectedID: 50)?.id
        let presetsOnly: Int? = RunePageWriter.pageToTakeOver([page(50, "Precision preset", deletable: false)], selectedID: 50)?.id
        let askedFirst: Bool = UserDefaults.standard.object(forKey: "replaceRunePageWhenFull") != nil || !AppSettings.shared.replaceRunePageWhenFull
        check("rune page that makes way when none is free", selectedOwn == 8 && selectedPreset == 2 && presetsOnly == nil && askedFirst,
              "selected page 8 gives up its slot: \(selectedOwn == 8); with a preset selected, your first page: \(selectedPreset == 2); presets only: nothing; off until you turn it on: \(askedFirst)")
    }
}

/// Both overlay windows over a game-like backdrop (snapshot only).
private struct OverlayGallery: View {
    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                // As in the app, the HUD tile is up only when a module in it is (not at a Rift loading screen).
                if OverlayManager.shared.visiblePanels.contains(where: { $0.window == .hud }) {
                    OverlayHost(window: .hud)
                }
                OverlayHost(window: .hudTab)
            }
            OverlayHost(window: .lanes)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            LinearGradient(colors: [Color(red: 0.30, green: 0.42, blue: 0.28), Color(red: 0.55, green: 0.50, blue: 0.36),
                                    Color(red: 0.20, green: 0.30, blue: 0.42)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
    }
}
