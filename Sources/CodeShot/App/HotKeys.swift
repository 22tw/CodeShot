import AppKit
import Carbon

struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var display: String

    static func carbonFlags(from f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        return m
    }

    static func symbols(carbon m: UInt32) -> String {
        var s = ""
        if m & UInt32(controlKey) != 0 { s += "⌃" }
        if m & UInt32(optionKey) != 0 { s += "⌥" }
        if m & UInt32(shiftKey) != 0 { s += "⇧" }
        if m & UInt32(cmdKey) != 0 { s += "⌘" }
        return s
    }

    var cocoaModifiers: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if carbonModifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        if carbonModifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if carbonModifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if carbonModifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        return f
    }

    /// Tecla sem modificadores, para `NSMenuItem.keyEquivalent`.
    var keyOnly: String { String(display.drop(while: { "⌃⌥⇧⌘".contains($0) })) }

    static func keyName(for event: NSEvent) -> String {
        let special: [UInt16: String] = [
            UInt16(kVK_Space): "Space", UInt16(kVK_Return): "↩", UInt16(kVK_Tab): "⇥",
            UInt16(kVK_Delete): "⌫", UInt16(kVK_ForwardDelete): "⌦", UInt16(kVK_Escape): "⎋",
            UInt16(kVK_LeftArrow): "←", UInt16(kVK_RightArrow): "→", UInt16(kVK_UpArrow): "↑", UInt16(kVK_DownArrow): "↓",
            UInt16(kVK_F1): "F1", UInt16(kVK_F2): "F2", UInt16(kVK_F3): "F3", UInt16(kVK_F4): "F4",
            UInt16(kVK_F5): "F5", UInt16(kVK_F6): "F6", UInt16(kVK_F7): "F7", UInt16(kVK_F8): "F8",
            UInt16(kVK_F9): "F9", UInt16(kVK_F10): "F10", UInt16(kVK_F11): "F11", UInt16(kVK_F12): "F12",
        ]
        if let s = special[event.keyCode] { return s }
        return (event.charactersIgnoringModifiers ?? "?").uppercased()
    }
}

/// Atalhos globais via Carbon `RegisterEventHotKey` (funciona sem permissão de Acessibilidade).
@MainActor
final class HotKeyManager {
    static let shared = HotKeyManager()

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var actions: [UInt32: AppAction] = [:]
    private var handlerInstalled = false
    private(set) var suspended = false
    /// Atalhos que o sistema recusou (em uso por outro app).
    private(set) var failed: Set<AppAction> = []

    private func storageKey(_ a: AppAction) -> String { "hotkey.\(a.rawValue)" }

    func combo(for a: AppAction) -> KeyCombo? {
        let key = storageKey(a)
        guard let data = UserDefaults.standard.data(forKey: key) else { return a.defaultCombo }
        if data.isEmpty { return nil } // explicitamente removido
        return try? JSONDecoder().decode(KeyCombo.self, from: data)
    }

    func setCombo(_ c: KeyCombo?, for a: AppAction) {
        let data = c.flatMap { try? JSONEncoder().encode($0) } ?? Data()
        UserDefaults.standard.set(data, forKey: storageKey(a))
        reloadAll()
        MenuBarController.shared.rebuildMenu()
    }

    func resetAll() {
        for a in AppAction.allCases { UserDefaults.standard.removeObject(forKey: storageKey(a)) }
        reloadAll()
        MenuBarController.shared.rebuildMenu()
    }

    func conflict(_ c: KeyCombo, excluding a: AppAction) -> AppAction? {
        AppAction.allCases.first { $0 != a && combo(for: $0).map { $0.keyCode == c.keyCode && $0.carbonModifiers == c.carbonModifiers } == true }
    }

    func suspend() { suspended = true; unregisterAll() }
    func resume() { suspended = false; reloadAll() }

    private func unregisterAll() {
        for (_, r) in refs { UnregisterEventHotKey(r) }
        refs.removeAll(); actions.removeAll()
    }

    func reloadAll() {
        unregisterAll()
        guard !suspended else { return }
        installHandlerIfNeeded()
        failed = []
        for (i, a) in AppAction.allCases.enumerated() {
            guard let c = combo(for: a) else { continue }
            let hkID = EventHotKeyID(signature: OSType(0x4353_4854), id: UInt32(i + 1)) // 'CSHT'
            var ref: EventHotKeyRef?
            let st = RegisterEventHotKey(c.keyCode, c.carbonModifiers, hkID, GetApplicationEventTarget(), 0, &ref)
            if st == noErr, let ref { refs[hkID.id] = ref; actions[hkID.id] = a }
            else { failed.insert(a); NSLog("CodeShot: falha ao registrar atalho \(c.display) para \(a.rawValue): \(st)") }
        }
    }

    fileprivate func fire(_ id: UInt32) {
        guard let a = actions[id] else { return }
        AppCoordinator.perform(a, fromShortcut: true)
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            let st = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            if st == noErr {
                let id = hk.id
                Task { @MainActor in HotKeyManager.shared.fire(id) }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
