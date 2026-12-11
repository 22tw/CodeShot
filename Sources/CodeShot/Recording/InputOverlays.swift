import AppKit
import QuartzCore

/// Event tap passivo (listen-only). Requer permissão de Acessibilidade/Monitoramento de Entrada.
final class EventTap {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let handler: (CGEventType, CGEvent) -> Void

    init?(mask: CGEventMask, handler: @escaping (CGEventType, CGEvent) -> Void) {
        self.handler = handler
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                        eventsOfInterest: mask, callback: { _, type, event, info in
            if let info {
                let tap = Unmanaged<EventTap>.fromOpaque(info).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let t = tap.tap { CGEvent.tapEnable(tap: t, enable: true) }
                } else {
                    tap.handler(type, event)
                }
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: me) else { return nil }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
    }

    deinit { stop() }
}

/// Janela transparente (sem cliques) usada pelas sobreposições que DEVEM aparecer no vídeo.
final class OverlayWindow: NSWindow {
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(frame, display: false)
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        level = .screenSaver
        hasShadow = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = NSView(frame: CGRect(origin: .zero, size: frame.size))
        contentView?.wantsLayer = true
    }
}

/// Anel animado em cada clique do mouse.
@MainActor
final class ClickHighlighter {
    let window: OverlayWindow
    private var tap: EventTap?
    private let screen: NSScreen

    init(screen: NSScreen) {
        self.screen = screen
        window = OverlayWindow(frame: screen.frame)
    }

    func start() -> Bool {
        window.orderFrontRegardless()
        let mask = CGEventMask(1 << CGEventType.leftMouseDown.rawValue) | CGEventMask(1 << CGEventType.rightMouseDown.rawValue)
        tap = EventTap(mask: mask) { [weak self] _, _ in
            Task { @MainActor in self?.pulse(at: NSEvent.mouseLocation) }
        }
        return tap != nil
    }

    func stop() { tap?.stop(); tap = nil; window.orderOut(nil) }

    private func pulse(at global: CGPoint) {
        guard let layer = window.contentView?.layer, NSMouseInRect(global, screen.frame, false) else { return }
        let p = CGPoint(x: global.x - screen.frame.minX, y: global.y - screen.frame.minY)
        let size = CGFloat(Prefs.double(PK.clickSize))
        let color = NSColor(hex: Prefs.string(PK.clickColorHex)) ?? .systemYellow
        let filled = Prefs.int(PK.clickStyle) == 1
        let ring = CAShapeLayer()
        ring.frame = CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)
        ring.path = CGPath(ellipseIn: CGRect(origin: .zero, size: CGSize(width: size, height: size)).insetBy(dx: 2, dy: 2), transform: nil)
        ring.fillColor = filled ? color.withAlphaComponent(0.45).cgColor : NSColor.clear.cgColor
        ring.strokeColor = color.cgColor
        ring.lineWidth = 3
        layer.addSublayer(ring)
        let scale = CABasicAnimation(keyPath: "transform.scale"); scale.fromValue = 0.4; scale.toValue = 1.0
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 1; fade.toValue = 0
        let g = CAAnimationGroup(); g.animations = [scale, fade]; g.duration = 0.55
        g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        g.isRemovedOnCompletion = false; g.fillMode = .forwards
        ring.add(g, forKey: "pulse")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { ring.removeFromSuperlayer() }
    }
}

/// Mostra as teclas pressionadas num HUD.
@MainActor
final class KeystrokeOverlay {
    let window: OverlayWindow
    private let label = NSTextField(labelWithString: "")
    private let box = NSVisualEffectView()
    private var tap: EventTap?
    private var hideWork: DispatchWorkItem?
    private let area: CGRect   // área gravada, global

    init(area: CGRect) {
        self.area = area
        window = OverlayWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 70))
        let dark = Prefs.bool(PK.keystrokesDark)
        box.material = .hudWindow
        box.appearance = NSAppearance(named: dark ? .vibrantDark : .vibrantLight)
        box.state = .active
        box.wantsLayer = true
        box.layer?.cornerRadius = 12
        box.alphaValue = 0
        label.font = .systemFont(ofSize: 30, weight: .semibold)
        label.textColor = dark ? .white : .black
        label.alignment = .center
        box.addSubview(label)
        window.contentView?.addSubview(box)
    }

    func start() -> Bool {
        window.orderFrontRegardless()
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        tap = EventTap(mask: mask) { [weak self] _, ev in
            let flags = ev.flags
            let ns = NSEvent(cgEvent: ev)
            let key = ns.map { KeyCombo.keyName(for: $0) } ?? "?"
            Task { @MainActor in self?.show(flags: flags, key: key) }
        }
        return tap != nil
    }

    func stop() { tap?.stop(); tap = nil; window.orderOut(nil) }

    private func show(flags: CGEventFlags, key: String) {
        var mods = ""
        if flags.contains(.maskControl) { mods += "⌃" }
        if flags.contains(.maskAlternate) { mods += "⌥" }
        if flags.contains(.maskShift) { mods += "⇧" }
        if flags.contains(.maskCommand) { mods += "⌘" }
        let hasCommandish = flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate)
        guard Prefs.bool(PK.keystrokesAllKeys) || hasCommandish else { return }
        label.stringValue = mods + key
        label.sizeToFit()
        let w = label.frame.width + 40, h: CGFloat = 60
        let pos = Prefs.int(PK.keystrokesPosition)
        let x: CGFloat = [area.minX + 24, area.midX - w / 2, area.maxX - w - 24][pos % 3]
        let y: CGFloat = pos < 3 ? area.maxY - h - 24 : area.minY + 24
        window.setFrame(CGRect(x: x, y: y, width: w, height: h), display: true)
        box.frame = CGRect(x: 0, y: 0, width: w, height: h)
        label.frame = CGRect(x: 20, y: (h - label.frame.height) / 2, width: label.frame.width, height: label.frame.height)
        box.alphaValue = 1
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.3; self?.box.animator().alphaValue = 0 }
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }
}
