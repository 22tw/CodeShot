import AppKit

/// Captura fixada na tela: janela flutuante sempre no topo, arrastável, com zoom,
/// cantos arredondados, sombra, borda, opacidade e modo "travado" (clique atravessa).
@MainActor
final class PinWindowController: NSObject, NSWindowDelegate {
    private static var all: [PinWindowController] = []
    static var hasLocked: Bool { all.contains { $0.window.ignoresMouseEvents } }

    let window: PinPanel
    private let view: PinView
    let image: CGImage
    let scale: CGFloat
    private let aspect: CGFloat

    static func show(image: CGImage, scale: CGFloat, at origin: CGPoint? = nil) {
        let c = PinWindowController(image: image, scale: scale, origin: origin)
        all.append(c)
        c.window.orderFrontRegardless()
    }

    static func unlockAll() {
        all.forEach { $0.setLocked(false) }
        MenuBarController.shared.rebuildMenu()
    }

    private init(image: CGImage, scale: CGFloat, origin: CGPoint?) {
        self.image = image
        self.scale = scale
        aspect = CGFloat(image.width) / CGFloat(max(1, image.height))
        var size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let screen = Geo.screenUnderMouse()
        let maxW = screen.visibleFrame.width * 0.6, maxH = screen.visibleFrame.height * 0.6
        if size.width > maxW || size.height > maxH {
            let f = min(maxW / size.width, maxH / size.height)
            size = CGSize(width: size.width * f, height: size.height * f)
        }
        let o = origin ?? CGPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2)
        window = PinPanel(contentRect: CGRect(origin: o, size: size), styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        view = PinView(frame: CGRect(origin: .zero, size: size))
        super.init()
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .floating
        window.animationBehavior = .none
        window.hasShadow = Prefs.bool(PK.pinShadow)
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = view
        view.controller = self
        view.configure(image: image)
    }

    func close() {
        window.orderOut(nil)
        Self.all.removeAll { $0 === self }
    }

    func zoom(by f: CGFloat) {
        var fr = window.frame
        let newW = min(max(80, fr.width * f), 6000)
        let newH = newW / aspect
        fr.origin.x += (fr.width - newW) / 2
        fr.origin.y += (fr.height - newH) / 2
        fr.size = CGSize(width: newW, height: newH)
        window.setFrame(fr, display: true)
    }

    func actualSize() {
        var fr = window.frame
        let s = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        fr.origin.y += fr.height - s.height
        fr.size = s
        window.setFrame(fr, display: true)
    }

    func setLocked(_ on: Bool) {
        window.ignoresMouseEvents = on
        view.alphaValue = on ? max(0.5, view.alphaValue) : view.alphaValue
        MenuBarController.shared.rebuildMenu()
        if on { Toast.show("Captura travada: cliques atravessam. Destrave pelo menu da barra.", symbol: "lock.fill", duration: 3) }
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(width: frameSize.width, height: frameSize.width / aspect)
    }

    // MARK: Menu de contexto

    func menu() -> NSMenu {
        let m = NSMenu()
        func add(_ t: String, _ s: Selector, _ key: String = "") { let i = m.addItem(withTitle: t, action: s, keyEquivalent: key); i.target = self }
        add("Copiar", #selector(copyImage), "c")
        add("Salvar…", #selector(saveImage), "s")
        add("Abrir no Editor", #selector(annotate))
        m.addItem(.separator())
        add("Tamanho Real", #selector(actualSizeAction), "0")
        let op = NSMenuItem(title: "Opacidade", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for v in [100, 75, 50, 25] {
            let i = sub.addItem(withTitle: "\(v)%", action: #selector(setOpacity(_:)), keyEquivalent: "")
            i.target = self; i.tag = v
            i.state = Int((view.alphaValue * 100).rounded()) == v ? .on : .off
        }
        op.submenu = sub
        m.addItem(op)
        add("Travar (clique atravessa)", #selector(lock))
        m.addItem(.separator())
        add("Fechar", #selector(closeAction), "w")
        return m
    }

    @objc private func copyImage() { ImageOps.copyToPasteboard(image: image, file: nil, scale: scale); Toast.show("Copiado") }
    @objc private func saveImage() {
        let name = FileNaming.make()
        let fmt = Prefs.string(PK.screenshotFormat)
        if let url = FilePrompts.save(suggestedName: "\(name).\(ImageOps.ext(for: fmt))", types: [ImageOps.utType(for: fmt)]) {
            try? ImageOps.write(image, to: url, format: fmt, pointScale: scale)
        }
    }
    @objc private func annotate() { AnnotateWindowController.open(image: image, scale: scale); close() }
    @objc private func actualSizeAction() { actualSize() }
    @objc private func setOpacity(_ sender: NSMenuItem) { view.alphaValue = CGFloat(sender.tag) / 100 }
    @objc private func lock() { setLocked(true) }
    @objc private func closeAction() { close() }
}

final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class PinView: NSView {
    weak var controller: PinWindowController?
    private let imageLayer = CALayer()
    private let closeButton = NSButton()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    @MainActor func configure(image: CGImage) {
        let radius: CGFloat = Prefs.bool(PK.pinRoundedCorners) ? 10 : 0
        layer?.cornerRadius = radius
        layer?.masksToBounds = true
        if Prefs.bool(PK.pinBorder) {
            layer?.borderWidth = 1
            layer?.borderColor = NSColor.white.withAlphaComponent(0.6).cgColor
        }
        imageLayer.contents = image
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.frame = bounds
        imageLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(imageLayer)

        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Fechar")
        closeButton.isBordered = false
        closeButton.contentTintColor = .white
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.frame = CGRect(x: 6, y: bounds.height - 26, width: 20, height: 20)
        closeButton.autoresizingMask = [.maxXMargin, .minYMargin]
        closeButton.isHidden = true
        addSubview(closeButton)
    }

    @objc private func closeClicked() { MainActor.assumeIsolated { controller?.close() } }

    override func mouseEntered(with event: NSEvent) { closeButton.isHidden = false }
    override func mouseExited(with event: NSEvent) { closeButton.isHidden = true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { MainActor.assumeIsolated { controller?.annotateFromDoubleClick() }; return }
        window?.makeKey()
        window?.performDrag(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let m = controller?.menu() else { return }
        NSMenu.popUpContextMenu(m, with: event, for: self)
    }

    override func scrollWheel(with event: NSEvent) {
        let d = event.scrollingDeltaY
        guard d != 0 else { return }
        MainActor.assumeIsolated { controller?.zoom(by: d > 0 ? 1.06 : 1 / 1.06) }
    }

    override func magnify(with event: NSEvent) {
        MainActor.assumeIsolated { controller?.zoom(by: 1 + event.magnification) }
    }

    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        let cmd = event.modifierFlags.contains(.command)
        switch (event.keyCode, cmd) {
        case (53, _): MainActor.assumeIsolated { controller?.close() }
        case (13, true): MainActor.assumeIsolated { controller?.close() }           // ⌘W
        case (8, true): MainActor.assumeIsolated { controller?.copyFromKey() }      // ⌘C
        default: super.keyDown(with: event)
        }
    }
}

extension PinWindowController {
    func annotateFromDoubleClick() { AnnotateWindowController.open(image: image, scale: scale); close() }
    func copyFromKey() { ImageOps.copyToPasteboard(image: image, file: nil, scale: scale); Toast.show("Copiado") }
}
