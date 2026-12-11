import AppKit

/// Oculta os ícones do desktop cobrindo-os com uma janela no nível dos ícones,
/// que mostra o papel de parede atual ou uma cor sólida.
@MainActor
final class DesktopIconsController {
    static let shared = DesktopIconsController()
    private var windows: [NSWindow] = []
    private var observer: NSObjectProtocol?
    var isHidden: Bool { !windows.isEmpty }

    func toggle() { isHidden ? show() : hide() }

    func hide() {
        guard windows.isEmpty else { return }
        for s in NSScreen.screens { windows.append(makeCover(for: s)) }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let d = DesktopIconsController.shared
                if d.isHidden { d.show(); d.hide() }
            }
        }
        MenuBarController.shared.rebuildMenu()
    }

    func show() {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        MenuBarController.shared.rebuildMenu()
    }

    /// Para "ocultar durante a captura": executa e restaura o estado anterior.
    func withHiddenIcons(_ body: @escaping (@escaping () -> Void) -> Void) {
        guard Prefs.bool(PK.hideIconsWhileCapturing), !isHidden else { body {}; return }
        hide()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            body { MainActor.assumeIsolated { DesktopIconsController.shared.show() } }
        }
    }

    private func makeCover(for screen: NSScreen) -> NSWindow {
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.setFrame(screen.frame, display: false)
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        w.isReleasedWhenClosed = false
        w.hasShadow = false
        let v = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        v.wantsLayer = true
        if Prefs.int(PK.desktopCoverMode) == 1 {
            v.layer?.backgroundColor = (NSColor(hex: Prefs.string(PK.desktopCoverColorHex)) ?? .black).cgColor
        } else if let img = ImageOps.desktopWallpaper(for: screen) {
            v.layer?.contents = img
            v.layer?.contentsGravity = .resizeAspectFill
        } else {
            v.layer?.backgroundColor = NSColor.black.cgColor
        }
        w.contentView = v
        w.orderFront(nil)
        return w
    }
}
