import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Geometria de telas

enum Geo {
    /// Altura da tela principal (origem do sistema de coordenadas global do AppKit).
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// AppKit global (origem inferior-esquerda) ⇄ CoreGraphics global (origem superior-esquerda).
    static func flip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }
    static func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: primaryHeight - p.y) }

    static func displayID(_ s: NSScreen) -> CGDirectDisplayID {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    static func screenUnderMouse() -> NSScreen {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Tela com maior interseção com o retângulo (AppKit global).
    static func screen(for r: CGRect) -> NSScreen? {
        NSScreen.screens.max { a, b in
            a.frame.intersection(r).width * a.frame.intersection(r).height <
            b.frame.intersection(r).width * b.frame.intersection(r).height
        }
    }
}

// MARK: - Cores

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let r, g, b, a: CGFloat
        if s.count == 8 {
            r = CGFloat((v >> 24) & 0xFF) / 255; g = CGFloat((v >> 16) & 0xFF) / 255
            b = CGFloat((v >> 8) & 0xFF) / 255; a = CGFloat(v & 0xFF) / 255
        } else {
            r = CGFloat((v >> 16) & 0xFF) / 255; g = CGFloat((v >> 8) & 0xFF) / 255
            b = CGFloat(v & 0xFF) / 255; a = 1
        }
        self.init(srgbRed: r, green: g, blue: b, alpha: a)
    }

    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
}

/// Binding SwiftUI ⇄ string hex guardada em UserDefaults.
struct HexColorPicker: View {
    let title: String
    @Binding var hex: String
    var body: some View {
        ColorPicker(title, selection: Binding(
            get: { Color(nsColor: NSColor(hex: hex) ?? .systemBlue) },
            set: { hex = NSColor($0).hexString }
        ), supportsOpacity: false)
    }
}

// MARK: - Sons (sons do sistema; nenhum ativo de terceiros)

enum Sound {
    enum Kind { case shutter, start, stop, done, error }

    /// Carregado uma vez (abrir o arquivo a cada captura atrasava a entrega).
    @MainActor private static let shutter: NSSound? = NSSound(
        contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif",
        byReference: true)

    @MainActor static func play(_ k: Kind) {
        guard Prefs.bool(PK.playSounds) else { return }
        let name: String
        switch k {
        case .shutter:
            if let s = shutter { s.stop(); s.play(); return }
            name = "Pop"
        case .start: name = "Tink"
        case .stop: name = "Pop"
        case .done: name = "Glass"
        case .error: name = "Basso"
        }
        NSSound(named: NSSound.Name(name))?.play()
    }
}

// MARK: - Toast (aviso flutuante curto)

@MainActor
enum Toast {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    static func show(_ message: String, symbol: String = "checkmark.circle.fill", duration: TimeInterval = 2.0, onClick: (() -> Void)? = nil) {
        panel?.orderOut(nil)
        let view = NSHostingView(rootView:
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.title3)
                Text(message).font(.system(size: 13, weight: .medium)).lineLimit(3)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .onTapGesture { onClick?(); panel?.orderOut(nil) }
        )
        view.layoutSubtreeIfNeeded()
        let size = view.fittingSize
        let screen = Geo.screenUnderMouse()
        let origin = CGPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + 60)
        let p = NSPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .statusBar
        p.animationBehavior = .none
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = view
        p.orderFrontRegardless()
        panel = p
        hideWork?.cancel()
        let w = DispatchWorkItem { MainActor.assumeIsolated { panel?.orderOut(nil) } }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: w)
    }
}

// MARK: - Diálogos de arquivo

@MainActor
enum FilePrompts {
    static func openImage(_ completion: @escaping (URL) -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { completion(u) }
    }

    static func chooseFolder(start: URL?) -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.directoryURL = start
        return p.runModal() == .OK ? p.url : nil
    }

    static func save(suggestedName: String, types: [UTType]) -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSSavePanel()
        p.nameFieldStringValue = suggestedName
        p.allowedContentTypes = types
        p.directoryURL = Prefs.exportURL
        p.canCreateDirectories = true
        return p.runModal() == .OK ? p.url : nil
    }

    static func askName(default def: String) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Nome do arquivo"
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Cancelar")
        let tf = NSTextField(frame: CGRect(x: 0, y: 0, width: 320, height: 24))
        tf.stringValue = def
        a.accessoryView = tf
        a.window.initialFirstResponder = tf
        return a.runModal() == .alertFirstButtonReturn ? tf.stringValue : nil
    }
}

// MARK: - Foco / Não Perturbe (via app Atalhos do usuário — sem APIs privadas)

enum FocusMode {
    static func run(shortcut name: String) {
        guard !name.isEmpty else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        p.arguments = ["run", name]
        try? p.run()
    }
}
