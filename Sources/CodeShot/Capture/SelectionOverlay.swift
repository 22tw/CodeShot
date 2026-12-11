import AppKit
import SwiftUI

enum SelectionMode { case area, allInOne, ocr, recording, scrolling, timer }

enum SelectionAction: String, CaseIterable {
    case capture, copy, annotate, pin, ocr, timer, scrolling, video, gif

    var symbol: String {
        switch self {
        case .capture: return "camera"
        case .copy: return "doc.on.clipboard"
        case .annotate: return "pencil.and.outline"
        case .pin: return "pin"
        case .ocr: return "text.viewfinder"
        case .timer: return "timer"
        case .scrolling: return "scroll"
        case .video: return "record.circle"
        case .gif: return "photo.stack"
        }
    }
    var help: String {
        switch self {
        case .capture: return "Capturar (↩)"
        case .copy: return "Capturar e copiar"
        case .annotate: return "Capturar e anotar"
        case .pin: return "Capturar e fixar"
        case .ocr: return "Capturar texto (OCR)"
        case .timer: return "Self-Timer"
        case .scrolling: return "Captura com rolagem"
        case .video: return "Gravar vídeo"
        case .gif: return "Gravar GIF"
        }
    }
}

struct SelectionResult {
    var rect: CGRect          // AppKit global
    var screen: NSScreen
    var frozen: CGImage?      // recorte da tela congelada, se houver
    var action: SelectionAction
}

/// Sobreposição de seleção de área em todas as telas (crosshair, lupa, alças, barra All-In-One).
@MainActor
final class SelectionOverlay {
    private static var active: SelectionOverlay?
    static var isActive: Bool { active != nil }

    var mode: SelectionMode
    /// Na preparação da gravação: GIF em vez de vídeo.
    var recordGIF = false
    private let completion: (SelectionResult?) -> Void
    private var windows: [SelectionWindow] = []
    private(set) var frozen: [CGDirectDisplayID: CGImage] = [:]
    var selection: CGRect?
    var selectionScreen: NSScreen?

    private init(mode: SelectionMode, completion: @escaping (SelectionResult?) -> Void) {
        self.mode = mode
        self.completion = completion
    }

    static func begin(mode: SelectionMode, initial: CGRect? = nil, recordGIF: Bool = false,
                      completion: @escaping (SelectionResult?) -> Void) {
        guard active == nil else { return }
        guard Permissions.ensureScreen() else { completion(nil); return }
        let o = SelectionOverlay(mode: mode, completion: completion)
        o.recordGIF = recordGIF
        active = o
        o.start(initial: initial)
    }

    /// All-In-One e gravação: a seleção fica ajustável até o usuário confirmar no painel.
    var isAdjustable: Bool { mode == .allInOne || mode == .recording }

    /// Botão do painel All-In-One. Vídeo/GIF não começam na hora: abrem a preparação da gravação.
    func hudAction(_ a: SelectionAction) {
        if a == .video || a == .gif {
            mode = .recording
            recordGIF = a == .gif
            refresh()
        } else {
            finish(a)
        }
    }

    func useFullScreen(_ screen: NSScreen) {
        selection = screen.frame
        selectionScreen = screen
        refresh()
    }

    /// Mostra a sobreposição na hora; a tela congelada chega em segundo plano
    /// (o próprio app é excluído da captura, então a sobreposição não aparece nela).
    private func start(initial: CGRect?) {
        // Sem NSApp.activate: o app da frente continua ativo, então nada na tela muda de aparência
        // (barras de título, seleção) quando a sobreposição aparece.
        for s in NSScreen.screens {
            let w = SelectionWindow(screen: s, overlay: self, frozen: nil)
            windows.append(w)
            w.orderFrontRegardless()
        }
        if let initial, let scr = Geo.screen(for: initial) {
            selection = initial.intersection(scr.frame)
            selectionScreen = scr
        }
        let under = Geo.screenUnderMouse()
        (windows.first { $0.targetScreen == under } ?? windows.first)?.makeKey()
        NSCursor.crosshair.push()
        refresh()

        let canFreeze = mode == .area || mode == .allInOne || mode == .ocr
        guard Prefs.bool(PK.freezeScreen) && canFreeze else { return }
        let cursor = Prefs.bool(PK.captureCursor)
        for s in NSScreen.screens {
            let id = Geo.displayID(s)
            Task { @MainActor [weak self] in
                guard let img = try? await ScreenCapturer.captureFull(s, showCursor: cursor, nativeColor: true),
                      let self, Self.active === self else { return }
                self.frozen[id] = img
                self.windows.first { $0.targetScreen == s }?.selectionView.setFrozen(img)
            }
        }
    }

    func refresh() { windows.forEach { $0.selectionView.refresh() } }

    func finish(_ action: SelectionAction) {
        guard let sel = selection, let scr = selectionScreen, sel.width >= 2, sel.height >= 2 else { cancel(); return }
        var crop: CGImage?
        if let full = frozen[Geo.displayID(scr)] {
            let s = scr.backingScaleFactor
            let px = CGRect(x: (sel.minX - scr.frame.minX) * s, y: (scr.frame.maxY - sel.maxY) * s,
                            width: sel.width * s, height: sel.height * s)
            crop = ImageOps.crop(full, px)
        }
        teardown()
        completion(SelectionResult(rect: sel.integral, screen: scr, frozen: crop, action: action))
    }

    func cancel() {
        teardown()
        completion(nil)
    }

    private func teardown() {
        NSCursor.pop()
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        Self.active = nil
    }
}

/// Painel não-ativante: recebe teclado/mouse sem tirar o foco do app da frente.
final class SelectionWindow: NSPanel {
    let targetScreen: NSScreen
    let selectionView: SelectionView

    init(screen: NSScreen, overlay: SelectionOverlay, frozen: CGImage?) {
        targetScreen = screen
        selectionView = SelectionView(screen: screen, overlay: overlay, frozen: frozen)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none               // sem fade/zoom de entrada
        becomesKeyOnlyIfNeeded = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = selectionView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class SelectionView: NSView {
    private enum Drag { case none, creating(CGPoint), moving(CGPoint, CGRect), resizing(Int, CGRect) }

    let screen: NSScreen
    unowned let overlay: SelectionOverlay
    private(set) var frozen: CGImage?
    private var drag: Drag = .none
    private var toolbar: NSView?

    // Camadas (Core Animation): arrastar só troca caminhos, sem redesenhar a tela inteira.
    private let imageLayer = CALayer()
    private let dimLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let handlesLayer = CAShapeLayer()
    private let labelLayer = CATextLayer()
    private let guidesLayer = CAShapeLayer()
    private let magLayer = CALayer()
    private let magCenter = CAShapeLayer()
    private var mouse: CGPoint?
    private var commandHeld = false

    init(screen: NSScreen, overlay: SelectionOverlay, frozen: CGImage?) {
        self.screen = screen
        self.overlay = overlay
        self.frozen = frozen
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        wantsLayer = true
        let root = layer!
        let scale = screen.backingScaleFactor
        for l in [imageLayer, dimLayer, borderLayer, handlesLayer, labelLayer, guidesLayer, magLayer] as [CALayer] {
            l.frame = bounds
            l.contentsScale = scale
            l.actions = ["contents": NSNull(), "path": NSNull(), "position": NSNull(), "bounds": NSNull(), "string": NSNull(), "hidden": NSNull()]
            root.addSublayer(l)
        }
        imageLayer.contentsGravity = .resize
        imageLayer.magnificationFilter = .nearest
        imageLayer.contents = frozen
        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = NSColor.black.withAlphaComponent(CGFloat(Prefs.double(PK.overlayDimOpacity))).cgColor
        borderLayer.fillColor = nil
        borderLayer.strokeColor = NSColor.white.cgColor
        borderLayer.lineWidth = 1
        handlesLayer.fillColor = NSColor.white.cgColor
        handlesLayer.strokeColor = NSColor.black.withAlphaComponent(0.35).cgColor
        handlesLayer.lineWidth = 1
        labelLayer.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        labelLayer.fontSize = 11
        labelLayer.foregroundColor = NSColor.white.cgColor
        labelLayer.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
        labelLayer.cornerRadius = 4
        labelLayer.alignmentMode = .center
        labelLayer.isHidden = true
        guidesLayer.fillColor = nil
        guidesLayer.strokeColor = NSColor.white.withAlphaComponent(0.6).cgColor
        guidesLayer.lineWidth = 1
        guidesLayer.lineDashPattern = [4, 4]
        magLayer.bounds = CGRect(x: 0, y: 0, width: 120, height: 120)
        magLayer.cornerRadius = 12
        magLayer.masksToBounds = true
        magLayer.borderColor = NSColor.white.cgColor
        magLayer.borderWidth = 2
        magLayer.magnificationFilter = .nearest
        magLayer.contentsGravity = .resize
        magLayer.backgroundColor = NSColor.black.cgColor
        magLayer.isHidden = true
        let cell = 120.0 / 15.0
        magCenter.frame = magLayer.bounds
        magCenter.path = CGPath(rect: CGRect(x: cell * 7, y: cell * 7, width: cell, height: cell), transform: nil)
        magCenter.fillColor = nil
        magCenter.strokeColor = NSColor.systemRed.cgColor
        magCenter.lineWidth = 1
        magCenter.actions = ["path": NSNull()]
        magLayer.addSublayer(magCenter)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self))
    }

    // MARK: Guias e lupa (opcionais, em Ajustes › Capturas)

    private var creating: Bool { if case .creating = drag { return true }; return false }

    private func updatePointer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let free = localSelection == nil || creating
        guard let m = mouse, free else { guidesLayer.path = nil; magLayer.isHidden = true; return }
        let mode = Prefs.int(PK.crosshairMode)
        if mode == 0 || (mode == 1 && commandHeld) {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 0, y: m.y)); p.addLine(to: CGPoint(x: bounds.width, y: m.y))
            p.move(to: CGPoint(x: m.x, y: 0)); p.addLine(to: CGPoint(x: m.x, y: bounds.height))
            guidesLayer.path = p
        } else { guidesLayer.path = nil }
        guard Prefs.bool(PK.showMagnifier), let frozen else { magLayer.isHidden = true; return }
        let s = screen.backingScaleFactor, n = 15
        let px = Int(m.x * s), py = Int((bounds.height - m.y) * s)
        magLayer.contents = frozen.cropping(to: CGRect(x: px - n / 2, y: py - n / 2, width: n, height: n))
        var o = CGPoint(x: m.x + 24, y: m.y - 144)
        if o.x + 120 > bounds.width { o.x = m.x - 144 }
        if o.y < 0 { o.y = m.y + 24 }
        magLayer.frame = CGRect(origin: o, size: CGSize(width: 120, height: 120))
        magLayer.isHidden = false
    }

    override func mouseMoved(with e: NSEvent) {
        mouse = convert(e.locationInWindow, from: nil)
        commandHeld = e.modifierFlags.contains(.command)
        NSCursor.crosshair.set()
        updatePointer()
    }
    override func mouseExited(with e: NSEvent) { mouse = nil; updatePointer() }
    override func flagsChanged(with e: NSEvent) { commandHeld = e.modifierFlags.contains(.command); updatePointer() }

    func setFrozen(_ img: CGImage) {
        frozen = img
        imageLayer.contents = img
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Coordenadas

    private func toGlobal(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + screen.frame.minX, y: p.y + screen.frame.minY) }
    private func toLocal(_ r: CGRect) -> CGRect { r.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY) }
    private var localSelection: CGRect? {
        guard let s = overlay.selection, overlay.selectionScreen == screen else { return nil }
        return toLocal(s)
    }
    private func setLocalSelection(_ r: CGRect) {
        let clamped = r.standardized.intersection(bounds)
        overlay.selection = clamped.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
        overlay.selectionScreen = screen
    }

    func refresh() {
        updateLayers()
        updatePointer()
        updateToolbar()
    }

    private func updateLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let dim = CGMutablePath()
        dim.addRect(bounds)
        if let sel = localSelection {
            dim.addRect(sel)
            borderLayer.path = CGPath(rect: sel.insetBy(dx: -0.5, dy: -0.5), transform: nil)
            if overlay.isAdjustable {
                let hp = CGMutablePath()
                handleRects(sel).forEach { hp.addEllipse(in: $0) }
                handlesLayer.path = hp
            } else { handlesLayer.path = nil }
            let s = screen.backingScaleFactor
            let text = "\(Int(sel.width * s)) × \(Int(sel.height * s))"
            let tw = (text as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)]).width
            var o = CGPoint(x: sel.minX, y: sel.maxY + 6)
            if o.y + 22 > bounds.height { o.y = sel.maxY - 24 }
            labelLayer.string = text
            labelLayer.frame = CGRect(x: o.x, y: o.y, width: ceil(tw) + 12, height: 17)
            labelLayer.isHidden = false
        } else {
            borderLayer.path = nil
            handlesLayer.path = nil
            labelLayer.isHidden = true
        }
        dimLayer.path = dim
        CATransaction.commit()
    }

    // MARK: Alças

    private func handleRects(_ r: CGRect) -> [CGRect] {
        let pts = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                   CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY),
                   CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]
        return pts.map { CGRect(x: $0.x - 5, y: $0.y - 5, width: 10, height: 10) }
    }

    private func resized(_ r: CGRect, handle: Int, to p: CGPoint) -> CGRect {
        var minX = r.minX, minY = r.minY, maxX = r.maxX, maxY = r.maxY
        switch handle {
        case 0: minX = p.x; minY = p.y
        case 1: minY = p.y
        case 2: maxX = p.x; minY = p.y
        case 3: maxX = p.x
        case 4: maxX = p.x; maxY = p.y
        case 5: maxY = p.y
        case 6: minX = p.x; maxY = p.y
        default: minX = p.x
        }
        return CGRect(x: min(minX, maxX), y: min(minY, maxY), width: abs(maxX - minX), height: abs(maxY - minY))
    }

    // MARK: Mouse

    override func mouseDown(with e: NSEvent) {
        window?.makeKey()
        let p = convert(e.locationInWindow, from: nil)
        if overlay.isAdjustable, let sel = localSelection {
            if let h = handleRects(sel).firstIndex(where: { $0.contains(p) }) { drag = .resizing(h, sel); return }
            if sel.contains(p) { drag = .moving(p, sel); return }
        }
        drag = .creating(p)
        overlay.selection = nil
        overlay.refresh()
    }

    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        mouse = p
        switch drag {
        case .creating(let a):
            var w = p.x - a.x, h = p.y - a.y
            if e.modifierFlags.contains(.shift) { let m = max(abs(w), abs(h)); w = w < 0 ? -m : m; h = h < 0 ? -m : m }
            setLocalSelection(CGRect(x: a.x, y: a.y, width: w, height: h))
        case .moving(let start, let orig):
            var r = orig.offsetBy(dx: p.x - start.x, dy: p.y - start.y)
            r.origin.x = min(max(0, r.origin.x), bounds.width - r.width)
            r.origin.y = min(max(0, r.origin.y), bounds.height - r.height)
            setLocalSelection(r)
        case .resizing(let h, let orig):
            setLocalSelection(resized(orig, handle: h, to: p))
        case .none: break
        }
        overlay.refresh()
    }

    override func mouseUp(with e: NSEvent) {
        let wasCreating: Bool = { if case .creating = drag { return true }; return false }()
        drag = .none
        let sel = localSelection
        let tiny = (sel?.width ?? 0) < 4 || (sel?.height ?? 0) < 4
        if tiny && wasCreating {
            if overlay.mode == .recording {
                setLocalSelection(bounds) // clique sem arrastar = tela inteira (ainda não grava)
                overlay.refresh()
            } else {
                overlay.selection = nil
                overlay.refresh()
            }
            return
        }
        if overlay.isAdjustable { overlay.refresh() } else { overlay.finish(defaultAction) }
    }

    private var defaultAction: SelectionAction {
        switch overlay.mode {
        case .ocr: return .ocr
        case .recording: return overlay.recordGIF ? .gif : .video
        case .scrolling: return .scrolling
        case .timer: return .timer
        default: return .capture
        }
    }

    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 53: overlay.cancel()                                   // Esc
        case 36, 76: if overlay.selection != nil { overlay.finish(defaultAction) } // Return
        case 123, 124, 125, 126:                                    // setas movem 1 pt (⇧ = 10)
            guard overlay.isAdjustable, var r = localSelection else { return }
            let d: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
            switch e.keyCode { case 123: r.origin.x -= d; case 124: r.origin.x += d; case 125: r.origin.y -= d; default: r.origin.y += d }
            setLocalSelection(r); overlay.refresh()
        default: super.keyDown(with: e)
        }
    }

    // MARK: Painéis (All-In-One / preparação da gravação / dica)

    private func updateToolbar() {
        toolbar?.removeFromSuperview()
        toolbar = nil
        if case .none = drag {} else { return }
        guard overlay.isAdjustable else { return }
        let sel = localSelection
        let root: AnyView
        if let sel {
            switch overlay.mode {
            case .recording:
                let gif = overlay.recordGIF
                let s = screen.backingScaleFactor
                root = AnyView(RecordingSetupHUD(
                    gif: gif, size: "\(Int(sel.width * s)) × \(Int(sel.height * s))",
                    setGIF: { [weak overlay] v in overlay?.recordGIF = v; overlay?.refresh() },
                    fullScreen: { [weak overlay, screen] in overlay?.useFullScreen(screen) },
                    record: { [weak overlay] in overlay?.finish(gif ? .gif : .video) },
                    cancel: { [weak overlay] in overlay?.cancel() }))
            default:
                root = AnyView(AllInOneHUD(act: { [weak overlay] a in overlay?.hudAction(a) },
                                           cancel: { [weak overlay] in overlay?.cancel() }))
            }
        } else {
            // Ainda sem seleção: dica só na tela onde está o mouse.
            guard overlay.selection == nil, screen == Geo.screenUnderMouse() else { return }
            let text = overlay.mode == .recording
                ? "Arraste para escolher a área da gravação, ou clique para usar a tela inteira"
                : "Arraste para selecionar uma área"
            root = AnyView(SelectionHintHUD(text: text))
        }
        let host = NSHostingView(rootView: root)
        let size = host.fittingSize
        var o: CGPoint
        if let sel {
            o = CGPoint(x: sel.midX - size.width / 2, y: sel.minY - size.height - 12)            // embaixo
            if o.y < 8 { o.y = sel.maxY + 12 }                                                    // em cima
            if o.y + size.height > bounds.height - 8 { o.y = sel.minY + 16 }                     // dentro
        } else {
            o = CGPoint(x: bounds.midX - size.width / 2, y: 90)
        }
        o.x = min(max(8, o.x), bounds.width - size.width - 8)
        host.frame = CGRect(origin: o, size: size)
        addSubview(host)
        toolbar = host
    }
}
