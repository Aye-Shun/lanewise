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

    /// ⌃⇧O turns the whole overlay on/off, ⌃⇧M toggles move mode for placing panels.
    static func registerDefaults() {
        let modifiers = UInt32(controlKey | shiftKey)
        shared.register(keyCode: UInt32(kVK_ANSI_O), modifiers: modifiers) {
            AppSettings.shared.overlayEnabled.toggle()
            OverlayManager.shared.refresh()
        }
        shared.register(keyCode: UInt32(kVK_ANSI_M), modifiers: modifiers) {
            OverlayManager.shared.isMoveMode.toggle()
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

    /// ⌃⇧B marks a moment, ⌃⇧D and ⌃⇧N mark a Dragon or Baron kill, ⌃⇧C copies the enemy spell timers for
    /// team chat. These are system-wide, so they are only held while a game is on and are released at once afterwards.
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
        guard active else { return }
        func add(_ keyCode: Int, _ action: @escaping @MainActor () -> Void) {
            if let id = register(keyCode: UInt32(keyCode), modifiers: UInt32(controlKey | shiftKey), handler: action) {
                inGameIDs.append(id)
            }
        }
        if wanted.bookmark {
            add(kVK_ANSI_B) { LiveEventLog.shared.addBookmark() }
        }
        if wanted.objectives {
            add(kVK_ANSI_D) { LiveEventLog.shared.toggleObjectiveMark(baron: false) }
            add(kVK_ANSI_N) { LiveEventLog.shared.toggleObjectiveMark(baron: true) }
        }
        if wanted.timers {
            add(kVK_ANSI_C) { CooldownTracker.shared.copyChatLine() }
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
