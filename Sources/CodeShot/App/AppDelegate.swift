import AppKit
import ServiceManagement

@main
enum CodeShotMain {
    static func main() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            withExtendedLifetime(delegate) { app.run() }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var cleanupTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.quitOtherInstances()
        Prefs.registerDefaults()
        NSApp.mainMenu = MainMenuBuilder.build()
        HistoryStore.shared.cleanup()
        MenuBarController.shared.install()
        HotKeyManager.shared.reloadAll()
        ScreenCapturer.prewarm()
        // Pré-carrega SwiftUI/toolbar do editor para a primeira abertura ser instantânea.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated { AnnotateWindowController.prewarm() } }
        cleanupTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in
            Task { @MainActor in HistoryStore.shared.cleanup() }
        }
        Updater.shared.start()
        if !Prefs.bool(PK.onboardingDone) {
            Prefs.set(true, PK.onboardingDone)
            PermissionsWindowController.show()
        }
    }

    /// Ao atualizar, a versão antiga pode continuar aberta segurando os atalhos globais
    /// (o Carbon só deixa um app registrar cada combinação). A nova fecha a antiga e assume.
    private static func quitOtherInstances() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0.processIdentifier != me }
        guard !others.isEmpty else { return }
        others.forEach { $0.terminate() }
        // espera até 2 s para os atalhos serem liberados
        let deadline = Date().addingTimeInterval(2)
        while others.contains(where: { !$0.isTerminated }) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        others.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
    }

    /// Abre arquivos (Finder "Abrir com") e URLs `codeshot://`.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.isFileURL {
                let ext = url.pathExtension.lowercased()
                if ["mov", "mp4", "m4v"].contains(ext) { VideoEditorWindowController.open(url: url) }
                else { AnnotateWindowController.open(url: url) }
            } else {
                URLSchemeHandler.handle(url)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        DesktopIconsController.shared.show()
    }
}

/// Apps "agente" não têm menu principal; sem um menu Editar, ⌘C/⌘V/⌘Z não funcionam em campos de texto.
enum MainMenuBuilder {
    @MainActor static func build() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Sobre o CodeShot", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Ajustes…", action: #selector(MenuBarController.openSettings), keyEquivalent: ",").target = MenuBarController.shared
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Encerrar CodeShot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Editar")
        edit.addItem(withTitle: "Desfazer", action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Refazer", action: NSSelectorFromString("redo:"), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Recortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Colar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Apagar", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        edit.addItem(withTitle: "Selecionar Tudo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let winItem = NSMenuItem(); main.addItem(winItem)
        let win = NSMenu(title: "Janela")
        win.addItem(withTitle: "Fechar", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(withTitle: "Minimizar", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winItem.submenu = win
        NSApp.windowsMenu = win
        return main
    }
}

/// Mostra o ícone no Dock enquanto houver janelas "documento" abertas (editor, vídeo, histórico).
@MainActor
enum AppPolicy {
    private static var docWindows = 0
    /// Chamado depois que a janela já está na tela: trocar a política (ícone no Dock) é lento,
    /// então fica para o próximo ciclo e não atrasa a abertura.
    static func documentOpened() {
        docWindows += 1
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if docWindows > 0 && NSApp.activationPolicy() != .regular {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
    }
    static func documentClosed() {
        docWindows = max(0, docWindows - 1)
        if docWindows == 0 { NSApp.setActivationPolicy(.accessory) }
    }
}

enum LoginItem {
    static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("CodeShot: login item \(on): \(error)")
        }
    }
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
}
