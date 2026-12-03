import Carbon.HIToolbox
import Foundation

/// System-wide hotkeys via Carbon's RegisterEventHotKey. These fire even while the game is
/// focused and, unlike an NSEvent global monitor, need no Accessibility permission.
@MainActor
final class HotKeys {
    static let shared = HotKeys()

    private var handlers: [UInt32: @MainActor () -> Void] = [:]
    private var references: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1
    private var handlerInstalled = false
    /// Hotkeys that exist only during a game, and whether we're in one.
    private var inGameIDs: [UInt32] = []
    private var inGameActive = false
    /// Which in-game hotkeys (the bookmark one, the Dragon and Baron ones, the spell timers one) `inGameIDs` was
    /// registered for.
    private var inGameWanted = (bookmark: false, objectives: false, timers: false)

    /// The two shortcuts that work any time: the overlay switch (⌃⇧O unless changed) and arrange mode (⌃⇧M).
    static func registerDefaults() {
        shared.registerAlways()
    }

    /// The always-on shortcuts' ids, and which of them the system let us have.
    private var alwaysIDs: [UInt32] = []
    private(set) var alwaysRegistered: Set<HotkeyAction> = []

    private func registerAlways() {
        alwaysIDs.forEach(unregister)
        alwaysIDs = []
        alwaysRegistered = []
        let settings = AppSettings.shared
        let actions: [(HotkeyAction, @MainActor () -> Void)] = [
            (.overlay, {
                AppSettings.shared.overlayEnabled.toggle()
                OverlayManager.shared.refresh()
            }),
            (.arrange, { OverlayManager.shared.isMoveMode.toggle() }),
        ]
        for (action, handler) in actions {
            let binding = settings.binding(action)
            if let id = register(keyCode: UInt32(binding.keyCode), modifiers: binding.carbonModifiers, handler: handler) {
                alwaysIDs.append(id)
                alwaysRegistered.insert(action)
            }
        }
    }

    /// A shortcut was changed in Settings: let go of the old keys and take the new ones. Before the app has
    /// registered anything (a snapshot, or launch) there is nothing to change.
    func rebind() {
        guard handlerInstalled, !isSuspended else { return }
        registerAlways()
        if inGameActive {
            inGameIDs.forEach(unregister)
            inGameIDs = []
            setInGameHotkeys(true)
        }
    }

    /// While a shortcut is being recorded in Settings its keys have to reach the recorder, so ours are let go
    /// until it is done.
    private(set) var isSuspended = false

    func setSuspended(_ suspended: Bool) {
        guard suspended != isSuspended else { return }
        isSuspended = suspended
        if suspended {
            alwaysIDs.forEach(unregister)
            alwaysIDs = []
            alwaysRegistered = []
            inGameIDs.forEach(unregister)
            inGameIDs = []
        } else {
            rebind()
        }
    }

    /// Returns the hotkey's id, or nil when the system refused it (another app holds the combination).
    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32, handler: @escaping @MainActor () -> Void) -> UInt32? {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var reference: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4C4E_5753), id: id) // 'LNWS'
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else { return nil }
        handlers[id] = handler
        references[id] = reference
        return id
    }

    func unregister(id: UInt32) {
        handlers[id] = nil
        if let reference = references.removeValue(forKey: id) { UnregisterEventHotKey(reference) }
    }

    /// Marking a moment (⌃⇧B unless changed), a Dragon or Baron kill (⌃⇧D, ⌃⇧N) and copying the enemy spell
    /// timers for team chat (⌃⇧C). These are system-wide, so they are only held while a game is on and are
    /// released at once afterwards.
    func setInGameHotkeys(_ active: Bool) {
        let settings = AppSettings.shared
        let wanted = (bookmark: active && settings.bookmarkHotkey, objectives: active && settings.objectiveHotkeys,
                      timers: active && settings.spellTimerHotkey)
        // Already in this state with every key held (this runs on each in-game phase change): nothing to
        // release or register again. A key another app holds is missing from the count, so it is retried.
        let expected = (wanted.bookmark ? 1 : 0) + (wanted.objectives ? 2 : 0) + (wanted.timers ? 1 : 0)
        if active == inGameActive, wanted == inGameWanted, inGameIDs.count == expected { return }
        inGameActive = active
        inGameWanted = wanted
        inGameIDs.forEach(unregister)
        inGameIDs = []
        // While a shortcut is being recorded nothing is held; `rebind` takes the keys afterwards.
        guard active, !isSuspended else { return }
        func add(_ action: HotkeyAction, _ handler: @escaping @MainActor () -> Void) {
            let binding = settings.binding(action)
            if let id = register(keyCode: UInt32(binding.keyCode), modifiers: binding.carbonModifiers, handler: handler) {
                inGameIDs.append(id)
            }
        }
        if wanted.bookmark {
            add(.bookmark) { LiveEventLog.shared.addBookmark() }
        }
        if wanted.objectives {
            add(.dragon) { LiveEventLog.shared.toggleObjectiveMark(baron: false) }
            add(.baron) { LiveEventLog.shared.toggleObjectiveMark(baron: true) }
        }
        if wanted.timers {
            add(.copyTimers) { CooldownTracker.shared.copyChatLine() }
        }
    }

    /// Applies a changed hotkey setting mid-game.
    func refreshInGameHotkeys() {
        if inGameActive { setInGameHotkeys(true) }
    }

    /// How many in-game hotkeys are registered right now (diagnostics).
    var inGameHotkeyCount: Int { inGameIDs.count }

    fileprivate func fire(_ id: UInt32) {
        handlers[id]?()
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr else { return status }
            let id = hotKeyID.id
            // Carbon delivers hotkey events on the main thread.
            MainActor.assumeIsolated { HotKeys.shared.fire(id) }
            return noErr
        }, 1, &eventType, nil, nil)
    }
}
