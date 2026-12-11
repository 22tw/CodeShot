import AppKit

/// API de automação: `codeshot://<comando>?param=valor`.
///
/// Comandos: all-in-one, capture-area (x,y,width,height opcionais), capture-previous-area,
/// capture-fullscreen (display=1..n), capture-window, self-timer, scrolling-capture, capture-text,
/// copy-area, copy-window, copy-fullscreen (só copiam), record-screen, record-gif, stop-recording, open-annotate (filepath), open-from-clipboard, pin (filepath),
/// open-history, toggle-desktop-icons, hide-desktop-icons, show-desktop-icons, restore-recently-closed,
/// add-quick-access-overlay (filepath), open-settings.
@MainActor
enum URLSchemeHandler {
    /// Esquemas declarados no Info.plist (o build de desenvolvimento usa um próprio).
    static let declaredSchemes: Set<String> = {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        let all = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }.map { $0.lowercased() }
        return all.isEmpty ? ["codeshot"] : Set(all)
    }()

    static func handle(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), declaredSchemes.contains(scheme) else { return }
        guard Prefs.bool(PK.allowURLScheme) else {
            let a = NSAlert()
            a.messageText = "Outro app tentou controlar o CodeShot"
            a.informativeText = "\(url.absoluteString)\n\nPermitir automação via URL scheme?"
            a.addButton(withTitle: "Permitir sempre")
            a.addButton(withTitle: "Bloquear")
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertFirstButtonReturn else { return }
            Prefs.set(true, PK.allowURLScheme)
            return handle(url)
        }
        let command = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        var params: [String: String] = [:]
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.forEach { params[$0.name] = $0.value ?? "" }

        switch command {
        case "stop-recording": RecordingCoordinator.shared.stop()
        case "hide-desktop-icons": DesktopIconsController.shared.hide()
        case "show-desktop-icons": DesktopIconsController.shared.show()
        case "open-settings": SettingsWindowController.show()
        case "add-quick-access-overlay":
            guard let p = params["filepath"], let l = ImageOps.load(URL(fileURLWithPath: p)) else { return }
            CaptureDelivery.deliverImage(l.image, scale: l.scale, context: FileNaming.Context(), actions: [.overlay])
        default:
            guard let action = AppAction(rawValue: command) else {
                Toast.show("Comando desconhecido: \(command)", symbol: "questionmark.circle"); return
            }
            AppCoordinator.perform(action, params: params)
        }
    }
}
