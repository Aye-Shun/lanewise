import AppKit
import SwiftUI

struct OverviewView: View {
    @Environment(GameMonitor.self) private var monitor
    @Environment(AppSettings.self) private var settings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                statusRows
                Toggle("Overlay", isOn: $settings.overlayEnabled)
            } header: {
                header
            } footer: {
                Text("Lanewise reads only the League client's local APIs. It never injects code or reads game memory.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            // A newer version is out (or is being installed): the same row as Settings → General → Updates.
            if AppUpdater.shared.wantsAttention {
                Section("Update") { UpdateRow() }
            }

            Section("Shortcuts") {
                LabeledContent("Show gold and items") {
                    HStack(spacing: 6) {
                        Keycap(key: "⇥ Tab")
                        Text("hold").font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
                    }
                }
                if settings.showOnShopKey {
                    LabeledContent("Toggle Next Item") { Keycap(key: settings.shopKeyName) }
                }
                LabeledContent("Time an enemy spell") { Text("Click its icon").foregroundStyle(Palette.secondaryLabel) }
                LabeledContent("Tell your team about a timed spell") {
                    Text("Type the time under its name").foregroundStyle(Palette.secondaryLabel)
                }
                LabeledContent("Hide a tile until the next game") { Keycap(key: "×") }
                LabeledContent("Overlay on or off") { KeycapRow(keys: settings.binding(.overlay).keys) }
                LabeledContent("Arrange panels") { KeycapRow(keys: settings.binding(.arrange).keys) }
                if settings.objectiveHotkeys {
                    LabeledContent("Mark a Dragon kill (in game)") { KeycapRow(keys: settings.binding(.dragon).keys) }
                    LabeledContent("Mark a Baron kill (in game)") { KeycapRow(keys: settings.binding(.baron).keys) }
                }
                if settings.bookmarkHotkey {
                    LabeledContent("Mark a moment on the timeline (in game)") { KeycapRow(keys: settings.binding(.bookmark).keys) }
                }
                if settings.spellTimerHotkey {
                    LabeledContent("Copy enemy spell timers again (in game)") { KeycapRow(keys: settings.binding(.copyTimers).keys) }
                }
                Text("Change these in Settings → Overlay → Shortcuts.")
                    .font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
            }

            Section("Preview without a game") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Explore every screen with sample players and real build data.")
                        .foregroundStyle(Palette.secondaryLabel)
                    HStack {
                        Button("Draft Preview") {
                            monitor.enterDemo(.champSelect)
                            Navigation.shared.selection = .draft
                        }
                        Button("Loading Screen Preview") {
                            monitor.enterDemo(.loadingScreen)
                            Navigation.shared.selection = .players
                        }
                        Button("In-Game Preview") {
                            monitor.enterDemo(.inGame)
                            Navigation.shared.selection = .players
                        }
                        Button("ARAM Mayhem Preview") {
                            monitor.enterDemo(.inGame, mode: .aramMayhem)
                            Navigation.shared.selection = .plan
                        }
                    }
                }
                .controlSize(.small)
            }

            Section {
                HStack(spacing: 16) {
                    SettingsLink { Text("Overlay Settings…") }
                    Button("Release Notes") { openWindow(id: "release-notes") }
                }
                .buttonStyle(.link)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
    }

    private var header: some View {
        let (symbol, color, headline): (String, Color, String) = switch monitor.status {
        case .connected: ("checkmark", Palette.positive, "Connected to League")
        case .searching: ("circle.dotted", Palette.secondaryLabel, "Waiting for League")
        case .demo: ("play.fill", Color.accentColor, "Previewing Sample Data")
        }
        let detail: String = switch monitor.status {
        case .connected: [monitor.me?.riotID, monitor.phase.label].compactMap { $0 }.joined(separator: " · ")
        case .searching: "Open League of Legends and sign in."
        case .demo: "Sample players · \(monitor.phase.label)"
        }
        return HStack(spacing: 12) {
            Circle().fill(color.opacity(0.15)).frame(width: 44, height: 44)
                .overlay(Image(systemName: symbol).font(.system(size: 22, weight: .medium)).foregroundStyle(color))
            VStack(alignment: .leading, spacing: 2) {
                Text(headline).font(.system(size: 22, weight: .semibold)).foregroundStyle(Palette.label)
                Text(detail).font(.system(size: 13)).foregroundStyle(Palette.secondaryLabel)
            }
        }
        .textCase(nil)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var statusRows: some View {
        LabeledContent("League client") {
            switch monitor.status {
            case .connected: Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(Palette.positive)
            case .searching: Label("Not running", systemImage: "circle.dotted").foregroundStyle(Palette.secondaryLabel)
            case .demo: Label("Preview", systemImage: "play.circle.fill").foregroundStyle(Color.accentColor)
            }
        }
        LabeledContent("Match", value: monitor.phase.label)
    }
}

// MARK: - Settings window

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            OverlaySettings().tabItem { Label("Overlay", systemImage: "rectangle.3.group") }
            PrivacySettings().tabItem { Label("Privacy", systemImage: "hand.raised") }
        }
        .frame(width: 520)
    }
}

struct GeneralSettings: View {
    @Environment(AppSettings.self) private var settings
    @State private var opensAtLogin = LoginItem.isEnabled
    @State private var loginError: String?
    @State private var diagnosticsCopied = false

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                UpdateRow()
                Toggle("Check for updates automatically", isOn: $settings.checksForUpdates)
                if settings.checksForUpdates {
                    Toggle("Notify me when an update is out", isOn: $settings.notifyUpdates)
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("Lanewise asks GitHub for its latest release: once a day at most, and never during a game or champ select. Nothing is downloaded until you click Update. The new version is then checked, takes the place of this copy, and Lanewise reopens with your settings as they were. If the new version can't open on this Mac, the one you had is put back. After an update macOS may ask again for Input Monitoring, if you use the Toggle Next Item shop key.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            Section {
                Toggle("Open Lanewise when you log in", isOn: Binding(
                    get: { opensAtLogin },
                    set: { on in
                        do {
                            try LoginItem.setEnabled(on)
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                        }
                        opensAtLogin = LoginItem.isEnabled
                    }
                ))
                .disabled(!LoginItem.isAvailable)
                Toggle("Show Draft when champ select starts", isOn: $settings.autoSwitchToLive)
            } header: {
                Text("Startup")
            } footer: {
                Text(loginFooter).foregroundStyle(Palette.secondaryLabel)
            }

            Section {
                Picker("Builds from", selection: $settings.buildTier) {
                    Text(myRankLabel).tag(BuildTierPreference.mine)
                    Text("Emerald and above").tag(BuildTierPreference.emeraldPlus)
                    Text("All ranks").tag(BuildTierPreference.all)
                }
            } header: {
                Text("Build data")
            } footer: {
                Text("When your rank has too few games, builds widen to Emerald and above (if you're Emerald or higher) and then to all ranks; below Emerald they go straight to all ranks. Flex games use Flex data; ARAM and other modes use all ranks.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            Section {
                Toggle("Show the pick board", isOn: $settings.showPickBoard)
                Toggle("Show the lane matchup", isOn: $settings.showMatchupCard)
                Toggle("Situational items", isOn: $settings.showSituationalItems)
                Toggle("Top players' builds", isOn: $settings.showProBuilds)
                if settings.showProBuilds {
                    Picker("Top players' builds from", selection: $settings.proBuildsRegion) {
                        ForEach(OPGGRegion.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                }
            } header: {
                Text("Champ select")
            } footer: {
                Text("Top players' builds come from OP.GG. Nothing is copied to your client until you click \"Use these runes and items\".")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            Section {
                Toggle("Import runes", isOn: $settings.autoImportRunes)
                Toggle("Replace one of my rune pages when none is free", isOn: $settings.replaceRunePageWhenFull)
                Toggle("Import the item build into the shop", isOn: $settings.importItemSets)
                Toggle("Set summoner spells", isOn: $settings.importSpells)
                if settings.importSpells {
                    Picker("Keep Flash on", selection: $settings.flashOnF) {
                        Text("D").tag(false)
                        Text("F").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
            } header: {
                Text("When you lock in a champion")
            } footer: {
                Text("Lanewise uses the common setup for your champion and role. It only creates or replaces its own \"Lanewise: <champion>\" rune page and item set, and sets your summoner spells; your other pages and sets are never changed. The one exception is yours to turn on: when League has no free rune page slot, Lanewise's page can take the place of the page you have selected (your first page, if a preset is selected). That happens once, after which Lanewise reuses its own page. In ARAM it follows rerolls and swaps.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            Section {
                Toggle("Accept matches automatically", isOn: $settings.autoAccept)
                Toggle("Notify me when a match is found", isOn: Binding(
                    get: { settings.notifyMatchFound },
                    set: { on in
                        settings.notifyMatchFound = on
                        if on { Notifier.requestAuthorization() }
                    }
                ))
            } header: {
                Text("Queue")
            } footer: {
                Text("Lanewise waits 2 seconds before accepting, so you can still decline, and never accepts after you've answered. Notifications only appear when League isn't the app in front.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            Section {
                Toggle("Notify me with a summary after each game", isOn: Binding(
                    get: { settings.notifyPostGame },
                    set: { on in
                        settings.notifyPostGame = on
                        if on { Notifier.requestAuthorization() }
                    }
                ))
                Toggle("Grade each game", isOn: $settings.showGameGrade)
                Toggle("Record a timeline of each game (last 50 kept on this Mac)", isOn: $settings.recordTimeline)
            } header: {
                Text("After a game")
            } footer: {
                Text("Your LP change, and how your KDA, CS and damage compared to your recent average. The same summary appears at the top of Match History. Press \(settings.binding(.bookmark).label) during a game to mark a moment on its timeline.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            Section {
                Toggle("Show today's session in the menu bar", isOn: $settings.sessionInMenuBar)
                Toggle("Suggest a break after losses in a row", isOn: $settings.tiltReminder)
                if settings.tiltReminder {
                    Picker("Suggest it after", selection: $settings.tiltLossStreak) {
                        ForEach([2, 3, 4, 5], id: \.self) { Text("\($0) losses in a row").tag($0) }
                    }
                }
            } header: {
                Text("Between games")
            } footer: {
                Text("Today starts at 5 AM. The break suggestion comes once per losing streak, between games, never during one.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            if DiscordPresence.isConfigured {
                Section {
                    Toggle("Show what I'm playing on Discord", isOn: $settings.discordStatus)
                } header: {
                    Text("Discord")
                } footer: {
                    Text("Shows your champion, mode and game time to your Discord friends.")
                        .foregroundStyle(Palette.secondaryLabel)
                }
            }

            Section {
                Toggle("Season win rates from OP.GG", isOn: $settings.seasonRecordsFromOPGG)
            } header: {
                Text("Players in your game")
            } footer: {
                Text("League tells Lanewise how many ranked games the other players won, but not how many they lost, so their season win rate is unknown. With this on, Lanewise asks OP.GG for each of them once the game has started (never in champ select), which sends their Riot IDs and your region to OP.GG. OP.GG's numbers can be a few games behind; a record that can't be this season's is left out.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            Section {
                Picker("Region when League isn't running", selection: Binding(
                    get: { settings.lookupRegion },
                    set: { settings.lookupRegion = $0 }
                )) {
                    Text("Automatic (last used: \(settings.lastKnownRegion ?? "NA"))").tag(String?.none)
                    ForEach(OPGGRegion.allCases) { Text($0.rawValue).tag(Optional($0.rawValue)) }
                }
            } header: {
                Text("Player Lookup")
            } footer: {
                Text("With League running, players are looked up through the client. Without it, OP.GG is asked, and needs the region.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            Section("Text size") {
                HStack {
                    Slider(value: $settings.textScale, in: 0.8...1.5, step: 0.1)
                    Text("\(Int((settings.textScale * 100).rounded()))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }

            Section {
                HStack {
                    Button("Copy Diagnostics") {
                        DiagnosticsReport.copy()
                        diagnosticsCopied = true
                    }
                    if diagnosticsCopied {
                        Label("Copied. Paste it where you're reporting the problem.", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 11)).foregroundStyle(Palette.positive)
                    }
                }
            } header: {
                Text("If something isn't working")
            } footer: {
                Text("Copies a description of what Lanewise sees: versions, your screens, League's window, each tile's window and your settings, now and as they were during your last game. It has no Riot ID and no player names in it, it only goes to the clipboard, and it is also under Help in the menu bar. For a tile that doesn't show in a game: play a minute, hold Tab once, then copy it.")
                    .foregroundStyle(Palette.secondaryLabel)
            }
        }
        .formStyle(.grouped)
        .onAppear { opensAtLogin = LoginItem.isEnabled }
    }

    private var loginFooter: String {
        if let loginError { return "Couldn't change the login item: \(loginError)" }
        if !LoginItem.isAvailable { return "Available when Lanewise runs as an app (scripts/build-app.sh)." }
        if LoginItem.needsApproval { return "Allow Lanewise in System Settings → General → Login Items." }
        return "Lanewise starts quietly in the menu bar, so the overlay is ready when you play. Closing its window keeps it running."
    }

    /// "My rank (Gold)" once the client has reported the rank (or it was known last time).
    private var myRankLabel: String {
        let tier = BuildTier.filter(for: .mine, rank: AccountStore.shared.buildRank, lastKnownTier: settings.lastKnownTier)
        return tier == "all" ? "My rank" : "My rank (\(BuildTier.label(tier)))"
    }
}

struct OverlaySettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(OverlayManager.self) private var overlay
    @State private var recordingKey = false
    @State private var keyMonitor: Any?
    @State private var hasInputMonitoring = KeyState.hasInputMonitoring
    /// The shortcut waiting for its new keys, and why the last keys pressed were not taken.
    @State private var recordingAction: HotkeyAction?
    @State private var shortcutNote: String?

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle(isOn: $settings.overlayEnabled) {
                    HStack {
                        Text("Show overlay in game")
                        Spacer()
                        KeycapRow(keys: settings.binding(.overlay).keys)
                    }
                }
            } footer: {
                Text("The × on a tile hides it until the next game. The switches below turn things off for good.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            Section {
                ForEach(OverlayPanelKind.hudModules) { panel in moduleToggle(panel) }
                Toggle("Note when your lane opponent finishes an item", isOn: $settings.enemyItemNotes)
            } header: {
                Text("In-game HUD")
            } footer: {
                Text("A narrow column on the left edge of the screen. Gold Diff and Next Item sit in a second tile underneath. The item note shows in the tile's header for 20 seconds, on Summoner's Rift.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            Section {
                Toggle("Sound before an objective respawns", isOn: $settings.objectiveSound)
                if settings.objectiveSound {
                    Picker("Play it", selection: $settings.objectiveSoundLead) {
                        ForEach([15, 30, 60], id: \.self) { Text("\($0) seconds before").tag($0) }
                    }
                }
                Toggle(isOn: $settings.objectiveHotkeys) {
                    HStack {
                        Text("Mark a Dragon or Baron kill")
                        Spacer()
                        KeycapRow(keys: settings.binding(.dragon).keys)
                        KeycapRow(keys: settings.binding(.baron).keys)
                    }
                }
                Toggle(isOn: $settings.bookmarkHotkey) {
                    HStack {
                        Text("Mark a moment on the timeline")
                        Spacer()
                        KeycapRow(keys: settings.binding(.bookmark).keys)
                    }
                }
            } header: {
                Text("Objectives")
            } footer: {
                Text("These shortcuts only work during a game. Marks add to the Objectives tile and the game's timeline.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            Section("Loading screen") {
                moduleToggle(.scout)
                Toggle("Enemy runes on Lanes", isOn: $settings.showEnemyRunes)
                Toggle("Lane matchup on Lanes", isOn: $settings.showMatchupCard)
                Toggle("ARAM Mayhem augments", isOn: $settings.showAugmentsOnLoading)
            }

            Section {
                LabeledContent("Gold Diff and Next Item", value: "While Tab is held")
                Toggle("Toggle Next Item with shop key", isOn: Binding(
                    get: { settings.showOnShopKey },
                    set: { on in
                        settings.showOnShopKey = on
                        if on && !KeyState.hasInputMonitoring { KeyState.requestInputMonitoring() }
                        hasInputMonitoring = KeyState.hasInputMonitoring
                    }
                ))
                if settings.showOnShopKey {
                    LabeledContent("Shop key") {
                        Button {
                            recordKey()
                        } label: {
                            if recordingKey { Text("Press a key…") } else { Keycap(key: settings.shopKeyName) }
                        }
                    }
                    HStack {
                        if hasInputMonitoring {
                            Label("Input Monitoring allowed", systemImage: "checkmark.shield.fill").foregroundStyle(Palette.positive)
                        } else {
                            Label("Input Monitoring needed", systemImage: "exclamationmark.shield.fill").foregroundStyle(Palette.caution)
                            Spacer()
                            Button("Open Privacy Settings…") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
                            }
                        }
                    }
                }
                Toggle("Keep everything on screen", isOn: $settings.showAlways)
                Toggle("Hide when League isn't in front", isOn: $settings.onlyOverGame)
            } header: {
                Text("When tiles appear")
            } footer: {
                Text("Spell Timers, CS/min and Objectives stay visible during Summoner's Rift games.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            Section {
                Toggle("Copy timers as you mark them", isOn: $settings.autoCopySpellTimers)
                Toggle(isOn: $settings.spellTimerHotkey) {
                    HStack {
                        Text("Copy them again with a shortcut")
                        Spacer()
                        KeycapRow(keys: settings.binding(.copyTimers).keys)
                    }
                }
            } header: {
                Text("Copying spell timers")
            } footer: {
                Text("League's in-game chat doesn't take text copied outside the game, so there you type: the game time each marked spell is back shows under the enemy's name in Spell Timers. The copy is for Discord or another app. When you mark an enemy spell, the spells still down and the time each is back go on the clipboard, like “Yasuo Flash 12:35, Zed Ignite 14:02”. A spell that comes back drops off, and the line leaves the clipboard when the game ends. Marking a spell replaces what was on the clipboard; anything you copy afterwards is left alone. The shortcut only works during a game.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            Section {
                ForEach(HotkeyAction.allCases) { action in
                    LabeledContent(action.title) {
                        Button {
                            if recordingAction == action { stopRecording() } else { recordShortcut(action) }
                        } label: {
                            if recordingAction == action {
                                Text("Press the new keys…")
                            } else {
                                KeycapRow(keys: settings.binding(action).keys)
                            }
                        }
                        .help("Click, then press the new keys")
                    }
                }
                if let shortcutNote {
                    Label(shortcutNote, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.caution)
                }
                if !settings.hotkeys.isEmpty {
                    Button("Reset to Defaults") {
                        stopRecording()
                        settings.hotkeys = [:]
                    }
                }
            } header: {
                Text("Shortcuts")
            } footer: {
                Text("Click a shortcut, then press the new keys with ⌃, ⌥ or ⌘ held. Esc cancels. They work while League is in front and are taken away from the game, so pick keys you don't use there. All but the first two are only held during a game.")
                    .foregroundStyle(Palette.secondaryLabel)
            }

            Section {
                percentSlider("Opacity", value: $settings.overlayOpacity)
                Picker("Timer format", selection: $settings.cooldownFormat) {
                    ForEach(CooldownFormat.allCases) { Text($0.label).tag($0) }
                }
                HStack {
                    Button(overlay.isMoveMode ? "Done Arranging" : "Arrange Tiles…") { overlay.isMoveMode.toggle() }
                    Button("Reset Positions") { overlay.resetPositions() }
                }
            } header: {
                Text("Look")
            } footer: {
                Text("Positions are remembered separately for Summoner's Rift, ARAM and Arena. The tiles sit above the game in Full Screen, Borderless and Windowed mode.")
                    .foregroundStyle(Palette.secondaryLabel)
            }
        }
        .formStyle(.grouped)
        .onDisappear { stopRecording() }
    }

    private func moduleToggle(_ panel: OverlayPanelKind) -> some View {
        @Bindable var settings = settings
        return Toggle(isOn: Binding(get: { settings.isEnabled(panel) }, set: { settings.setEnabled(panel, $0) })) {
            HStack(spacing: 10) {
                PanelTile(kind: panel)
                VStack(alignment: .leading, spacing: 1) {
                    Text(panel.title)
                    Text(panel.summary).font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
                }
            }
        }
    }

    private func percentSlider(_ title: String, value: Binding<Double>) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: 0.4...1)
                Text("\(Int((value.wrappedValue * 100).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
            }
            .frame(width: 240)
        }
    }

    private func recordKey() {
        stopRecording()
        recordingKey = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            settings.shopKeyCode = Int(event.keyCode)
            stopRecording()
            return nil
        }
    }

    /// Waits for the keys of a shortcut. Our own shortcuts are let go meanwhile, so that pressing one of them
    /// reaches this recorder (and can be refused as taken) rather than doing what it does.
    private func recordShortcut(_ action: HotkeyAction) {
        stopRecording()
        recordingAction = action
        HotKeys.shared.setSuspended(true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let binding = HotkeyBinding(event: event)
            if binding.keyCode == HotkeyBinding.escapeKeyCode, !binding.hasModifiers {
                stopRecording()
            } else if !binding.isUsable {
                shortcutNote = "Hold ⌃, ⌥ or ⌘ with the key: \(binding.label) alone is something you type."
            } else if let other = HotkeyBindings.conflict(binding, for: action, current: settings.binding) {
                shortcutNote = "\(binding.label) is already “\(other.title)”."
            } else {
                settings.setBinding(binding, for: action)
                stopRecording()
            }
            return nil
        }
    }

    private func stopRecording() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        recordingKey = false
        recordingAction = nil
        shortcutNote = nil
        HotKeys.shared.setSuspended(false)
    }
}

struct PrivacySettings: View {
    private let rows: [(String, String, String)] = [
        ("desktopcomputer", "Player data", "Read from your League client on this Mac, including your friends list, only to spot duo partners in your games. Your client credentials never leave it."),
        ("hexagon", "TFT comps", "OP.GG's public comps and item recipes, and Riot's names and icons, loaded when you open TFT Comps. Opening a unit or an item there asks OP.GG for its item statistics, which sends that unit's or item's id. The same for everyone: nothing about you is sent, and no TFT game is read."),
        ("globe", "Builds and opponents", "From OP.GG's public API. Champion names, roles, game mode and your rank tier. For top players' builds, the region you pick in Settings and the Riot IDs of the players on OP.GG's public champion leaderboard (nobody from your games). The Riot ID and region you search, only when you look a player up without League running. The Riot IDs of the other players in your game, only if you turn on Season win rates from OP.GG (it is off unless you do)."),
        ("photo.on.rectangle", "Icons and game data", "From Riot's Data Dragon, plus a few rune icons from CommunityDragon."),
        ("square.and.pencil", "Changes to your client", "Its own \"Lanewise: <champion>\" rune page and item set, and your summoner spells, when you lock in (each has its own switch); the rune page when you click Apply to Client; a top player's build as its own rune page and item set (or just the item set) when you click \"Use these runes and items\"; and accepting a match when auto-accept is on. One of your own rune pages is replaced only if you turn on \"Replace one of my rune pages when none is free\" and League has no free slot. Your other pages and sets are never touched. No accounts, no tracking."),
        ("internaldrive", "Game timelines and results", "Game timelines and your recent results (for the session and Progress) are stored on this Mac, never sent anywhere. The last 50 timelines and 300 results are kept; turn timelines off in General settings."),
        ("bubble.left", "Discord status", "Off unless you turn it on; sent only to the Discord app on this Mac."),
        ("arrow.down.circle", "Updates", "Lanewise asks GitHub for its latest release, once a day at most (turn that off in General settings), and downloads a new version from there only when you click Update. Nothing about you or your games is sent."),
        ("doc.on.clipboard", "Your clipboard", "Written when you mark an enemy spell (the timers, to paste outside the game, unless you turn that off) and when you click a Copy button. Read only when you click Paste Lobby in Player Lookup, to find the Riot IDs in what you copied from the lobby's chat; nothing else on it is kept or sent."),
        ("stethoscope", "Diagnostics", "Copy Diagnostics puts a description of your screens, windows and settings on the clipboard, and nowhere else, with the last 80 steps Lanewise took with League (phases, how many players loaded, what a rune import found and did), which are kept on this Mac. It has no Riot ID, no player names and no champions in it."),
    ]

    var body: some View {
        Form {
            Section {
                ForEach(rows, id: \.1) { symbol, title, detail in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(Palette.secondaryLabel).frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                            Text(detail).font(.system(size: 11)).foregroundStyle(Palette.secondaryLabel)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct ReleaseNotesView: View {
    private let releases: [(String, [String])] = [
        ("1.6.2", [
            "A rank that League didn't send no longer shows as Unranked: it is asked for again, and says Couldn't load if it still doesn't come",
            "Season win rates from OP.GG (Settings, off by default): League gives other players' ranked wins but not their losses, so Lanewise can ask OP.GG for both once the game has started. It sends their Riot IDs to OP.GG, which is why it is yours to turn on",
            "Players shows the season under each rank: the win rate where it is known, otherwise the wins",
            "Copy Diagnostics now includes the last steps Lanewise took with League: phases, how a game's players loaded, and what each rune import found and did. Counts and outcomes only, no names",
            "Signing in to another account drops the last account's rank, champions and mastery at once, and the Progress calendar no longer counts another account's games",
            "Four Teamfight Tactics item descriptions no longer show a stray question mark",
        ]),
        ("1.6.1", [
            "Spell Timers shows the game time each marked spell is back, under the enemy's name, so you can type it to your team",
            "The copied timers were never going to paste into League's chat: the game ignores text copied outside it. Lanewise no longer says they will; the copy is for Discord or another app",
            "Players no longer keeps your last game's teams up through the next champ select",
            "Rune import replaces Lanewise's page on whichever account you are signed in to, and checks that League selected it",
            "No free rune page slot? Draft now has Replace Selected Page, so Lanewise's page takes the place of yours (only if you say so, and only once)",
            "Other players no longer show a 100% solo win rate: League gives their wins but not their losses, so Lanewise shows their wins, and the Lanes tile shows the win rate over their recent games",
            "A match history that failed to load is asked for again, and says Couldn't load instead of No games",
        ]),
        ("1.6", [
            "TFT units and items: TFT Comps has two new lists. Units shows the item builds each unit ends games with most and the single items it holds most; Items shows what each item does, what it is built from and which units hold it most. Click a unit or an item on a comp to get there",
            "Search TFT Comps by comp, unit or trait",
            "Champion pages: Best against (who the champion beats most) and Best partners (who it wins most with, role by role)",
            "Your own shortcuts: change any of Lanewise's hotkeys in Settings → Overlay → Shortcuts",
            "Void Grubs and Rift Herald join the objective timers",
            "Enemy item notes: a short note in the HUD when your lane opponent finishes an item (turn it off in Settings → Overlay)",
            "Paste Lobby: a button in Player Lookup that reads the champ select chat straight from the clipboard, every line of it",
            "The LP graph shows where a ranked game is missing (one played while Lanewise wasn't running) as a dashed stretch instead of drawing through it",
            "Safer updates: if a new version can't open on this Mac, Lanewise puts the one you had back and says so",
            "Copy Diagnostics (Help menu, the menu bar icon, Settings → General): a plain-text picture of what Lanewise sees, to paste when something isn't working. No Riot ID, no player names, nothing about your games",
            "Fixes from a review of everything added since 1.3: taking back a spell mark no longer overwrites your clipboard, a dropped connection mid-game keeps the chat line, a skill point taken ahead of the usual order is counted, the LP graph starts from your rank after the game and keeps two accounts apart, every favourite shows, one pasted chat line finds its player, and TFT Comps asks again for what didn't load",
        ]),
        ("1.5", [
            "TFT Comps: a new screen with OP.GG's meta comps for Teamfight Tactics. Each comp shows its board with where every unit stands, the boards on the way there (around level 5 and 7), the items for each carry and the order to give them, and its traits",
            "TFT item recipes: the sheet of what two components make, with what each item does",
            "It is a reference for before and between games. Lanewise still leaves TFT games alone: it doesn't read your board and gives no advice during a game, which is what Riot's rules for TFT ask",
        ]),
        ("1.4", [
            "LP over time: Progress now opens with a graph of your ladder position game by game, worked back from your rank with the LP change of each ranked game Lanewise recorded. Solo/Duo and Flex",
            "ARAM on champion pages: switch any champion's page in Champions between Ranked and ARAM for its ARAM runes, spells, skill order and build",
            "Add to Shop: put any champion's build into League's in-game shop from its page in Champions, not only when you lock in",
            "Biggest movers this patch: who climbed and who fell the most in each role, above the tier list",
            "Look up a whole lobby: paste the champ select chat into Player Lookup and every player is looked up, with rank, recent results and most-played champions",
            "Favourites in Player Lookup: star a player to keep them one click away",
            "A notification when a newer Lanewise is out (once per version; Settings → General → Updates)",
        ]),
        ("1.3", [
            "Champions (⌘0): OP.GG's tier list for every role, with each champion's tier, win, pick and ban rate and how far it moved since last patch. Order it your way, or search every role at once",
            "Open any champion from the list for its runes (with Apply to Client), spells, skill order, build and hardest matchups. It works with no game running, and without League for everything but Apply to Client",
            "Next Item now also says which skill to level next, from OP.GG's order for your champion and the points the game reports, and Level up when a point is waiting",
            "Lane matchup shows what your opponent usually builds: their keystone, core items and spells",
            "Tell your team about the spells you've timed: marking an enemy spell puts the spells that are down, and the game time each is back, on the clipboard, so you only open chat and paste. ⌃⇧C copies them again, and Settings → Overlay has a switch for each",
            "The HUD, the Lanes tile and everything holding Tab adds now show over League in Full Screen mode, not only in Borderless and Windowed. A tile whose saved spot is off the screen at the game's resolution is brought back onto it, and the Tab section goes beside the HUD when there is no room under it",
            "Update from inside the app: Settings → General → Updates (or Lanewise → Check for Updates…) finds a newer version, downloads it, replaces this copy and reopens. No more GitHub or Terminal",
            "Draft warns as champ select starts when League has no free rune page slot, so you can make room before you lock in",
            "Champion Pool: click a champion to open its page in Champions",
        ]),
        ("1.2.1", [
            "Lane matchup, the pick board's Matchup order and Top players' builds now work for Lee Sin, Master Yi, Xin Zhao, Jarvan IV, Wukong, Nunu, Miss Fortune, Twisted Fate, Dr. Mundo, Tahm Kench, Aurelion Sol and Renata Glasc, as your champion or your lane opponent. OP.GG wanted their names written another way",
            "The pick board's Team fit no longer counts magic damage champions such as Fizz, Akali, Diana and Gwen as physical",
            "Top players' builds count jungle camps, so a jungler's CS is right",
            "⌃⇧D and ⌃⇧N mark a Dragon or Baron only when its row says Up, like a click on it, and pressing again takes the mark back",
            "Match History keeps the games it has loaded when it refreshes and when League is closed",
            "Builds stay on screen while they are refreshed. If OP.GG can't be reached, the builds it gave earlier are used, and a request that didn't get through is tried once more",
            "Teamfight Tactics games are left alone: no overlay, no requests",
            "Champion, item, rune and spell data is kept on this Mac: Lanewise starts faster, works when it opens at login before the network is up, and tries again if the download fails",
            "Builds from source with Xcode 16",
        ]),
        ("1.2", [
            "Lane matchup: how your champion fares against your lane opponent, with runes, items, spells and a tip, before the game starts",
            "Builds from your rank: runes, items and spells use games at your rank, widening when there are too few games: to Emerald and above if you're Emerald or higher, then to all ranks (below Emerald, straight to all ranks). Flex games use Flex data",
            "Pick board: in champ select, the strongest champions for your role that are still available (the ones you don't own are dimmed), sorted by Meta, Matchup, Team fit or your own results",
            "Enemy runes on the Lanes tile, with a note when someone isn't on their usual keystone",
            "Objectives: when Dragon, Baron and inhibitors respawn, with an optional sound. Press ⌃⇧D or ⌃⇧N to mark a kill you saw",
            "ARAM Mayhem augments that perform well on your champion, at the loading screen and optionally in game",
            "Game grade: an overall letter and one each for combat, damage, farming, vision, survival and teamplay after Summoner's Rift and ARAM games, with your recent average beside each number",
            "Champion Pool: your champions by role, which are strong this patch and which drag you down",
            "Game timeline: kills, objectives and the gold lead of each game, kept for your last 50 games. Press ⌃⇧B in game to mark a moment",
            "Player Lookup works without League running: pick a region and search any Riot ID",
            "Situational items: when the enemy stacks healing, shields, tanks or one damage type, the late item that answers it and why",
            "Top players' builds: the latest ranked game of top players on your champion in a region, and one click copies their runes and items to the client",
            "Win-rate calendar and skill radar: your last weeks by day, and how you fight, farm and keep vision over your last 20 games, on the new Progress screen (⌘9)",
            "Improvement challenges: one goal over your next 5 games, such as fewer deaths or more CS per minute, done when you hit it in 3",
            "Duo partners: your win rate and stats with each friend you queue with",
            "Session tracker: today's wins, losses, LP change and streak in the menu bar menu",
            "Break reminder: an optional nudge between games after a few losses in a row",
            "Discord status: your champion, mode and game time as Discord Rich Presence, off unless you turn it on",
        ]),
        ("1.1", [
            "Recall is now called Lanewise. Your settings carry over; you can delete Recall and remove it from Login Items in System Settings",
            "A new app icon",
        ]),
        ("1.0", [
            "Match History: recent games with builds, stats and full details, and a summary after each game",
            "Lock in a champion and its runes, item build and summoner spells are set up for you",
            "Draft: common build, spells, skill order, ban suggestions, enemy spells by likely role, duo synergy (beta)",
            "Players: rank, LP, season and recent win rates, champion stats, mastery, streak and smurf notes, premade detection",
            "Player Lookup: search any Riot ID for their rank, recent games and champion pool",
            "In game: one HUD tile with live Spell Timers, CS per minute, Gold Diff and Next Item, plus Lanes at the loading screen",
            "Tiles your way: gold and items while Tab is held or always, × to hide until the next game, per-mode positions, text size and opacity",
            "Queue: optional auto-accept, and a notification when a match is found",
            "Open at login, with a menu bar icon so Lanewise keeps running after you close its window",
        ]),
    ]

    var body: some View {
        Form {
            ForEach(releases, id: \.0) { version, notes in
                Section("Lanewise \(version)") {
                    ForEach(notes, id: \.self) { Text($0) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 480, minHeight: 400)
    }
}
