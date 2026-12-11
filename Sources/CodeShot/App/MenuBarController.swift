import AppKit

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    static let shared = MenuBarController()

    private var statusItem: NSStatusItem?
    private let menu = NSMenu()

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = MenuBarGlyph.image
        item.button?.imagePosition = .imageLeading
        menu.delegate = self
        item.menu = menu
        statusItem = item
        rebuildMenu()
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu() }

    func rebuildMenu() {
        menu.removeAllItems()

        if RecordingCoordinator.shared.isRecording {
            let stop = NSMenuItem(title: "Parar Gravação", action: #selector(stopRecording), keyEquivalent: "")
            stop.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: nil)
            stop.target = self
            menu.addItem(stop)
            menu.addItem(.separator())
        }

        for (gi, group) in AppAction.menuGroups.enumerated() {
            if gi > 0 { menu.addItem(.separator()) }
            for action in group {
                let title = action == .toggleDesktopIcons
                    ? (DesktopIconsController.shared.isHidden ? "Mostrar Ícones do Desktop" : "Ocultar Ícones do Desktop")
                    : action.title
                let mi = NSMenuItem(title: title, action: #selector(performAction(_:)), keyEquivalent: "")
                mi.target = self
                mi.representedObject = action.rawValue
                mi.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)
                if let c = HotKeyManager.shared.combo(for: action) {
                    let k = c.keyOnly
                    if k.count == 1 {
                        mi.keyEquivalent = k.lowercased()
                        mi.keyEquivalentModifierMask = c.cocoaModifiers
                    }
                }
                menu.addItem(mi)
            }
        }

        if PinWindowController.hasLocked {
            menu.addItem(.separator())
            let unlock = NSMenuItem(title: "Destravar Capturas Fixadas", action: #selector(unlockPins), keyEquivalent: "")
            unlock.target = self
            menu.addItem(unlock)
        }

        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Ajustes…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let upd = NSMenuItem(title: "Procurar Atualizações…", action: #selector(checkUpdates), keyEquivalent: "")
        upd.target = self
        menu.addItem(upd)
        let perms = NSMenuItem(title: "Permissões…", action: #selector(openPermissions), keyEquivalent: "")
        perms.target = self
        menu.addItem(perms)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Encerrar CodeShot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    @objc private func checkUpdates() { Task { await Updater.shared.check(userInitiated: true) } }

    @objc private func performAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let a = AppAction(rawValue: raw) else { return }
        // Deixa o menu fechar antes de mostrar overlays.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            MainActor.assumeIsolated { AppCoordinator.perform(a) }
        }
    }

    @objc func openSettings() { SettingsWindowController.show() }
    @objc private func openPermissions() { PermissionsWindowController.show() }
    @objc private func stopRecording() { RecordingCoordinator.shared.stop() }
    @objc private func unlockPins() { PinWindowController.unlockAll() }

    /// Exibe o tempo de gravação ao lado do ícone (ou volta ao normal com `nil`).
    func setRecording(elapsed: String?) {
        guard let button = statusItem?.button else { return }
        if let elapsed {
            button.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Gravando")
            button.contentTintColor = .systemRed
            button.title = Prefs.bool(PK.showTimeInMenuBar) ? " \(elapsed)" : ""
        } else {
            button.image = MenuBarGlyph.image
            button.contentTintColor = nil
            button.title = ""
        }
    }
}
