import AppKit

struct PickedWindow {
    let id: CGWindowID
    let frame: CGRect          // AppKit global
    let appName: String
    let title: String
    let shift: Bool
    let option: Bool
}

/// Destaca a janela sob o cursor e captura ao clicar.
@MainActor
final class WindowPicker {
    private static var active: WindowPicker?
    private var windows: [NSWindow] = []
    private let completion: (PickedWindow?) -> Void
    fileprivate var hovered: (id: CGWindowID, frame: CGRect, app: String, title: String)?

    private init(completion: @escaping (PickedWindow?) -> Void) { self.completion = completion }

    static func begin(completion: @escaping (PickedWindow?) -> Void) {
        guard active == nil, Permissions.ensureScreen() else { return }
        let p = WindowPicker(completion: completion)
        active = p
        p.start()
    }

    private func start() {
        // Não ativa o CodeShot: a janela capturada mantém a aparência de janela ativa.
        for s in NSScreen.screens {
            let w = PickerWindow(contentRect: s.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.animationBehavior = .none
            w.becomesKeyOnlyIfNeeded = false
            w.hidesOnDeactivate = false
            w.setFrame(s.frame, display: false)
            w.level = .screenSaver
            w.isOpaque = false
            w.backgroundColor = .clear
            w.acceptsMouseMovedEvents = true
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.contentView = PickerView(picker: self, screen: s)
            w.orderFrontRegardless()
            windows.append(w)
        }
        windows.first { $0.screen == Geo.screenUnderMouse() }?.makeKey()
        NSCursor.pointingHand.push()
        update(at: NSEvent.mouseLocation)
    }

    /// Lista janelas na ordem z (frente → trás) e pega a primeira sob o ponto.
    func update(at p: CGPoint) {
        let cg = Geo.flip(p)
        let pid = ProcessInfo.processInfo.processIdentifier
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        hovered = nil
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? Int32) != pid,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bd = info[kCGWindowBounds as String] as? [String: Any],
                  let b = CGRect(dictionaryRepresentation: bd as CFDictionary),
                  b.width > 40, b.height > 40, b.contains(cg),
                  let id = info[kCGWindowNumber as String] as? CGWindowID else { continue }
            hovered = (id, Geo.flip(b), info[kCGWindowOwnerName as String] as? String ?? "", info[kCGWindowName as String] as? String ?? "")
            break
        }
        windows.forEach { $0.contentView?.needsDisplay = true }
    }

    func pick(shift: Bool, option: Bool) {
        let h = hovered
        teardown()
        guard let h else { completion(nil); return }
        completion(PickedWindow(id: h.id, frame: h.frame, appName: h.app, title: h.title, shift: shift, option: option))
    }

    func cancel() { teardown(); completion(nil) }

    private func teardown() {
        NSCursor.pop()
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        Self.active = nil
    }
}

private final class PickerWindow: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class PickerView: NSView {
    unowned let picker: WindowPicker
    let screen: NSScreen

    init(picker: WindowPicker, screen: NSScreen) {
        self.picker = picker
        self.screen = screen
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseMoved(with e: NSEvent) { picker.update(at: NSEvent.mouseLocation) }
    override func mouseDown(with e: NSEvent) {
        picker.pick(shift: e.modifierFlags.contains(.shift), option: e.modifierFlags.contains(.option))
    }
    override func keyDown(with e: NSEvent) { if e.keyCode == 53 { picker.cancel() } }

    override func draw(_ dirtyRect: NSRect) {
        guard let h = picker.hovered else { return }
        let local = h.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        guard local.intersects(bounds) else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.25).setFill()
        NSBezierPath(roundedRect: local, xRadius: 10, yRadius: 10).fill()
        NSColor.controlAccentColor.setStroke()
        let b = NSBezierPath(roundedRect: local.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10); b.lineWidth = 2; b.stroke()
        let label = "\(h.app)\(h.title.isEmpty ? "" : " — \(h.title)")" as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white]
        let sz = label.size(withAttributes: attrs)
        let bg = CGRect(x: local.midX - sz.width / 2 - 10, y: local.midY - sz.height / 2 - 6, width: sz.width + 20, height: sz.height + 12)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: bg, xRadius: 8, yRadius: 8).fill()
        label.draw(at: CGPoint(x: bg.minX + 10, y: bg.minY + 6), withAttributes: attrs)
    }
}
