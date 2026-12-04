import Carbon.HIToolbox
import Foundation
import Observation

/// What the overlay can show. Lanes is its own window (loading-screen scouting); the rest are
/// modules stacked together in one HUD window.
enum OverlayPanelKind: String, CaseIterable, Identifiable {
    case scout, cooldowns, gold, build, farm, objectives, augments

    var id: String { rawValue }

    /// HUD modules, top to bottom. The always-visible ones (Spell Timers, CS/min, Objectives) come first so
    /// they never move when the Tab-only modules appear below them.
    static let hudModules: [OverlayPanelKind] = [.cooldowns, .farm, .objectives, .augments, .gold, .build]

    var window: OverlayWindowKind {
        switch self {
        case .scout: .lanes
        case .cooldowns, .farm, .objectives, .augments: .hud
        case .gold, .build: .hudTab
        }
    }

    var title: String {
        switch self {
        case .scout: "Lanes"
        case .cooldowns: "Spell Timers"
        case .gold: "Gold Diff"
        case .build: "Next Item"
        case .farm: "CS/min"
        case .objectives: "Objectives"
        case .augments: "ARAM Augments"
        }
    }

    var symbol: String {
        switch self {
        case .scout: "person.2.fill"
        case .cooldowns: "timer"
        case .gold: "plusminus"
        case .build: "bag.fill"
        case .farm: "chart.bar.fill"
        case .objectives: "flag.checkered"
        case .augments: "sparkles"
        }
    }

    var summary: String {
        switch self {
        case .scout: "Each lane's two players with rank, recent win rate and notes. Shown at the loading screen, and in game while Tab is held."
        case .cooldowns: "Click an enemy's summoner spell when you see it cast; it counts down live."
        case .gold: "Item gold against your lane opponent, plus team totals."
        case .build: "The next item in a common build, adjusted to what you own, and the skill to level next."
        case .farm: "A small row with your CS per minute, total CS and share of lane minions."
        case .objectives: "When Void Grubs and the Rift Herald spawn, and when Dragon, Baron, inhibitors and, after a soul, Elder Dragon come back, counted from the kills Riot announces. Once a Dragon, Elder Dragon or Baron row says Up, click it to mark a kill you saw."
        case .augments: "ARAM Mayhem only: augments that perform well on your champion, from OP.GG, as a reference list."
        }
    }
}

/// The overlay windows. The HUD is two tiles: the always-visible one, and the Tab section that
/// hangs directly under it (a child window, so it moves with it). Showing the Tab section is a
/// plain show/hide rather than a resize of the HUD.
enum OverlayWindowKind: String, CaseIterable {
    case lanes = "scout"
    case hud
    case hudTab

    var title: String {
        switch self {
        case .lanes: "Lanes"
        case .hud: "HUD"
        case .hudTab: "HUD (Tab)"
        }
    }

    /// The window whose × hides this one.
    var dismissGroup: OverlayWindowKind { self == .hudTab ? .hud : self }
}

/// User preferences, persisted to UserDefaults and applied live (no Apply button).
@Observable @MainActor
final class AppSettings {
    static let shared = AppSettings()

    var enabledPanels: Set<OverlayPanelKind> {
        didSet { defaults.set(enabledPanels.map(\.rawValue), forKey: "panels") }
    }
    var overlayEnabled: Bool { didSet { defaults.set(overlayEnabled, forKey: "overlayEnabled") } }
    /// Tab (hold) always shows panels; these two triggers are additive.
    var showOnShopKey: Bool { didSet { defaults.set(showOnShopKey, forKey: "showOnShopKey") } }
    var showAlways: Bool { didSet { defaults.set(showAlways, forKey: "showAlways") } }
    var shopKeyCode: Int { didSet { defaults.set(shopKeyCode, forKey: "shopKeyCode") } }
    var cooldownFormat: CooldownFormat { didSet { defaults.set(cooldownFormat.rawValue, forKey: "cooldownFormat") } }
    var overlayOpacity: Double { didSet { defaults.set(overlayOpacity, forKey: "overlayOpacity") } }
    /// Shared text size for the app window and every overlay panel.
    var textScale: Double { didSet { defaults.set(textScale, forKey: "textScale") } }
    var onlyOverGame: Bool { didSet { defaults.set(onlyOverGame, forKey: "onlyOverGame") } }
    var autoSwitchToLive: Bool { didSet { defaults.set(autoSwitchToLive, forKey: "autoSwitchToLive") } }
    /// Put the common rune page into League as soon as you lock in a champion.
    var autoImportRunes: Bool { didSet { defaults.set(autoImportRunes, forKey: "autoImportRunes") } }
    /// When League has no free rune page slot, Lanewise's page takes the place of one of the player's own. Off until
    /// the player says so: it is the one case where a page Lanewise didn't make is removed.
    var replaceRunePageWhenFull: Bool { didSet { defaults.set(replaceRunePageWhenFull, forKey: "replaceRunePageWhenFull") } }
    /// Look up the other players of a game on OP.GG for their season's wins and losses, which the League client gives
    /// for your own account only. Off until the player says so: it sends their Riot IDs to OP.GG.
    var seasonRecordsFromOPGG: Bool { didSet { defaults.set(seasonRecordsFromOPGG, forKey: "seasonRecordsFromOPGG") } }
    /// Write the common build into the in-game shop when you lock in.
    var importItemSets: Bool { didSet { defaults.set(importItemSets, forKey: "importItemSets") } }
    /// Set the common summoner spells when you lock in.
    var importSpells: Bool { didSet { defaults.set(importSpells, forKey: "importSpells") } }
    var flashOnF: Bool { didSet { defaults.set(flashOnF, forKey: "flashOnF") } }
    /// Accept the ready check for you (off by default: accepting while away earns a dodge).
    var autoAccept: Bool { didSet { defaults.set(autoAccept, forKey: "autoAccept") } }
    var notifyMatchFound: Bool { didSet { defaults.set(notifyMatchFound, forKey: "notifyMatchFound") } }
    var notifyPostGame: Bool { didSet { defaults.set(notifyPostGame, forKey: "notifyPostGame") } }
    /// Which rank's games builds, runes and matchups come from.
    var buildTier: BuildTierPreference { didSet { defaults.set(buildTier.rawValue, forKey: "buildTier") } }
    /// The user's tier as of the last time the client reported it ("GOLD", "UNRANKED"), so builds
    /// don't switch data sets every launch while the rank is still loading.
    var lastKnownTier: String? { didSet { Self.store(lastKnownTier, "lastKnownTier", defaults) } }
    var showMatchupCard: Bool { didSet { defaults.set(showMatchupCard, forKey: "showMatchupCard") } }
    var showPickBoard: Bool { didSet { defaults.set(showPickBoard, forKey: "showPickBoard") } }
    var pickBoardSort: PickBoardSort { didSet { defaults.set(pickBoardSort.rawValue, forKey: "pickBoardSort") } }
    var showEnemyRunes: Bool { didSet { defaults.set(showEnemyRunes, forKey: "showEnemyRunes") } }
    var objectiveSound: Bool { didSet { defaults.set(objectiveSound, forKey: "objectiveSound") } }
    /// Seconds before an objective respawns that the sound plays.
    var objectiveSoundLead: Int { didSet { defaults.set(objectiveSoundLead, forKey: "objectiveSoundLead") } }
    /// ⌃⇧D and ⌃⇧N mark a Dragon or Baron kill (registered only during a game).
    var objectiveHotkeys: Bool {
        didSet {
            defaults.set(objectiveHotkeys, forKey: "objectiveHotkeys")
            HotKeys.shared.refreshInGameHotkeys()
        }
    }
    var showAugmentsOnLoading: Bool { didSet { defaults.set(showAugmentsOnLoading, forKey: "showAugmentsOnLoading") } }
    var showGameGrade: Bool { didSet { defaults.set(showGameGrade, forKey: "showGameGrade") } }
    /// Keep the kills and objectives of each game on this Mac (the newest 50 games).
    var recordTimeline: Bool { didSet { defaults.set(recordTimeline, forKey: "recordTimeline") } }
    /// ⌃⇧B marks a moment on the game's timeline (registered only during a game).
    var bookmarkHotkey: Bool {
        didSet {
            defaults.set(bookmarkHotkey, forKey: "bookmarkHotkey")
            HotKeys.shared.refreshInGameHotkeys()
        }
    }
    /// ⌃⇧C copies the enemy spells that are down, and when they're back, to paste outside the game (registered only during a game).
    var spellTimerHotkey: Bool {
        didSet {
            defaults.set(spellTimerHotkey, forKey: "spellTimerHotkey")
            HotKeys.shared.refreshInGameHotkeys()
        }
    }
    /// Marking (or clearing) an enemy spell puts the spells that are down, and when they're back, on the clipboard.
    var autoCopySpellTimers: Bool { didSet { defaults.set(autoCopySpellTimers, forKey: "autoCopySpellTimers") } }
    /// Ask GitHub once a day whether a newer Lanewise is out. Installing it always takes a click.
    var checksForUpdates: Bool { didSet { defaults.set(checksForUpdates, forKey: "checksForUpdates") } }
    /// A notification when the daily check finds a newer Lanewise (once per version).
    var notifyUpdates: Bool { didSet { defaults.set(notifyUpdates, forKey: "notifyUpdates") } }
    /// The shortcuts that were changed, by action (`HotkeyAction`'s raw value); the rest keep their defaults.
    var hotkeys: [String: HotkeyBinding] {
        didSet {
            defaults.set(HotkeyBindings.encode(hotkeys), forKey: "hotkeys")
            HotKeys.shared.rebind()
        }
    }

    func binding(_ action: HotkeyAction) -> HotkeyBinding {
        hotkeys[action.rawValue] ?? action.defaultBinding
    }

    /// Changes a shortcut. The default is kept as no change, so a later version can move a default.
    func setBinding(_ binding: HotkeyBinding, for action: HotkeyAction) {
        var updated = hotkeys
        updated[action.rawValue] = binding == action.defaultBinding ? nil : binding
        hotkeys = updated
    }

    /// A note in the HUD's header when the lane opponent finishes an item.
    var enemyItemNotes: Bool { didSet { defaults.set(enemyItemNotes, forKey: "enemyItemNotes") } }
    /// OP.GG region for Player Lookup when League isn't running; nil follows the account's region.
    var lookupRegion: String? { didSet { Self.store(lookupRegion, "lookupRegion", defaults) } }
    var lastKnownRegion: String? { didSet { Self.store(lastKnownRegion, "lastKnownRegion", defaults) } }
    var showSituationalItems: Bool { didSet { defaults.set(showSituationalItems, forKey: "showSituationalItems") } }
    var showProBuilds: Bool { didSet { defaults.set(showProBuilds, forKey: "showProBuilds") } }
    /// OP.GG region whose top players' builds are shown.
    var proBuildsRegion: String { didSet { defaults.set(proBuildsRegion, forKey: "proBuildsRegion") } }
    /// Today's wins, losses and LP at the top of the menu bar menu.
    var sessionInMenuBar: Bool { didSet { defaults.set(sessionInMenuBar, forKey: "sessionInMenuBar") } }
    /// Suggest a break between games after `tiltLossStreak` losses in a row.
    var tiltReminder: Bool { didSet { defaults.set(tiltReminder, forKey: "tiltReminder") } }
    var tiltLossStreak: Int { didSet { defaults.set(tiltLossStreak, forKey: "tiltLossStreak") } }
    /// Show the champion, mode and game time as Discord Rich Presence (off until turned on).
    var discordStatus: Bool { didSet { defaults.set(discordStatus, forKey: "discordStatus") } }

    var effectiveLookupRegion: String { lookupRegion ?? lastKnownRegion ?? "NA" }

    var importsLoadout: Bool { autoImportRunes || importItemSets || importSpells }

    private let defaults = UserDefaults.standard

    private init() {
        let d = UserDefaults.standard
        // Version 2 merged the in-game panels into one HUD; start everyone on the new defaults.
        // Version 3 turns on the CS/min row, keeping the other switches as they were.
        // Version 4 turns on the Objectives row (the ARAM augments row stays off until chosen).
        let version = d.integer(forKey: "settingsVersion")
        var panels = Self.defaultPanels
        if version >= 2, let stored = d.stringArray(forKey: "panels") {
            panels = Set(stored.compactMap(OverlayPanelKind.init(rawValue:)))
            if version < 3 { panels.insert(.farm) }
            if version < 4 { panels.insert(.objectives) }
        }
        if version < 4 {
            d.set(panels.map(\.rawValue), forKey: "panels")
            d.set(4, forKey: "settingsVersion")
        }
        enabledPanels = panels
        overlayEnabled = d.object(forKey: "overlayEnabled") as? Bool ?? true
        showOnShopKey = d.bool(forKey: "showOnShopKey")
        showAlways = d.bool(forKey: "showAlways")
        shopKeyCode = d.object(forKey: "shopKeyCode") as? Int ?? kVK_ANSI_P
        cooldownFormat = d.string(forKey: "cooldownFormat").flatMap(CooldownFormat.init(rawValue:)) ?? .minutesSeconds
        overlayOpacity = d.object(forKey: "overlayOpacity") as? Double ?? 0.95
        textScale = d.object(forKey: "textScale") as? Double ?? 1.0
        onlyOverGame = d.object(forKey: "onlyOverGame") as? Bool ?? true
        autoSwitchToLive = d.object(forKey: "autoSwitchToLive") as? Bool ?? true
        autoImportRunes = d.object(forKey: "autoImportRunes") as? Bool ?? true
        replaceRunePageWhenFull = d.bool(forKey: "replaceRunePageWhenFull")
        seasonRecordsFromOPGG = d.bool(forKey: "seasonRecordsFromOPGG")
        importItemSets = d.object(forKey: "importItemSets") as? Bool ?? true
        importSpells = d.object(forKey: "importSpells") as? Bool ?? true
        flashOnF = d.bool(forKey: "flashOnF")
        autoAccept = d.bool(forKey: "autoAccept")
        notifyMatchFound = d.object(forKey: "notifyMatchFound") as? Bool ?? true
        notifyPostGame = d.object(forKey: "notifyPostGame") as? Bool ?? true
        buildTier = d.string(forKey: "buildTier").flatMap(BuildTierPreference.init(rawValue:)) ?? .mine
        lastKnownTier = d.string(forKey: "lastKnownTier")
        showMatchupCard = d.object(forKey: "showMatchupCard") as? Bool ?? true
        showPickBoard = d.object(forKey: "showPickBoard") as? Bool ?? true
        pickBoardSort = d.string(forKey: "pickBoardSort").flatMap(PickBoardSort.init(rawValue:)) ?? .meta
        showEnemyRunes = d.object(forKey: "showEnemyRunes") as? Bool ?? true
        objectiveSound = d.bool(forKey: "objectiveSound")
        objectiveSoundLead = d.object(forKey: "objectiveSoundLead") as? Int ?? 30
        objectiveHotkeys = d.object(forKey: "objectiveHotkeys") as? Bool ?? true
        showAugmentsOnLoading = d.object(forKey: "showAugmentsOnLoading") as? Bool ?? true
        showGameGrade = d.object(forKey: "showGameGrade") as? Bool ?? true
        recordTimeline = d.object(forKey: "recordTimeline") as? Bool ?? true
        bookmarkHotkey = d.object(forKey: "bookmarkHotkey") as? Bool ?? true
        spellTimerHotkey = d.object(forKey: "spellTimerHotkey") as? Bool ?? true
        autoCopySpellTimers = d.object(forKey: "autoCopySpellTimers") as? Bool ?? true
        checksForUpdates = d.object(forKey: "checksForUpdates") as? Bool ?? true
        enemyItemNotes = d.object(forKey: "enemyItemNotes") as? Bool ?? true
        hotkeys = HotkeyBindings.decode(d.data(forKey: "hotkeys"))
        notifyUpdates = d.object(forKey: "notifyUpdates") as? Bool ?? true
        lookupRegion = d.string(forKey: "lookupRegion")
        lastKnownRegion = d.string(forKey: "lastKnownRegion")
        showSituationalItems = d.object(forKey: "showSituationalItems") as? Bool ?? true
        showProBuilds = d.object(forKey: "showProBuilds") as? Bool ?? true
        proBuildsRegion = d.string(forKey: "proBuildsRegion") ?? "KR"
        sessionInMenuBar = d.object(forKey: "sessionInMenuBar") as? Bool ?? true
        tiltReminder = d.object(forKey: "tiltReminder") as? Bool ?? true
        tiltLossStreak = d.object(forKey: "tiltLossStreak") as? Int ?? 3
        discordStatus = d.bool(forKey: "discordStatus")
    }

    static let defaultPanels: Set<OverlayPanelKind> = [.scout, .cooldowns, .farm, .objectives, .gold, .build]

    private static func store(_ value: String?, _ key: String, _ defaults: UserDefaults) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    func isEnabled(_ panel: OverlayPanelKind) -> Bool {
        enabledPanels.contains(panel)
    }

    func setEnabled(_ panel: OverlayPanelKind, _ on: Bool) {
        if on { enabledPanels.insert(panel) } else { enabledPanels.remove(panel) }
    }

    var shopKeyName: String {
        KeyNames.name(for: shopKeyCode)
    }
}

enum KeyNames {
    private static let letters: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E", kVK_ANSI_F: "F",
        kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R",
        kVK_ANSI_S: "S", kVK_ANSI_T: "T", kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z", kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_Tab: "Tab", kVK_Space: "Space", kVK_Escape: "Esc", kVK_Return: "Return", kVK_Delete: "Delete",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/",
        kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`",
    ]

    static func name(for code: Int) -> String {
        letters[code] ?? "Key \(code)"
    }
}
