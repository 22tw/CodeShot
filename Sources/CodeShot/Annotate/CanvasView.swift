import AppKit

/// Canvas interativo do editor. Eixo Y para baixo (flipped); coordenadas do documento = view + renderRect.origin.
final class CanvasView: NSView, NSTextFieldDelegate {
    /// Margem em volta do documento (onde a sombra aparece).
    static let pad: CGFloat = 40
    private enum Drag {
        case none
        case creating(UUID)
        case moving(UUID, CGPoint)
        case handle(UUID, Int)
        case cropping(CGPoint)
    }

    let doc: AnnotateDocument
    var onCommand: (String) -> Void = { _ in }
    private var drag: Drag = .none
    private var editor: NSTextField?
    private var editingID: UUID?
    private var dragStartedUndo = false

    init(doc: AnnotateDocument) {
        self.doc = doc
        super.init(frame: CGRect(origin: .zero, size: Self.paddedSize(doc)))
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    static func paddedSize(_ doc: AnnotateDocument) -> CGSize {
        CGSize(width: doc.renderRect.width + pad * 2, height: doc.renderRect.height + pad * 2)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    func sync() {
        let s = Self.paddedSize(doc)
        if frame.size != s { setFrameSize(s) }
        needsDisplay = true
    }

    private var origin: CGPoint { CGPoint(x: doc.renderRect.minX - Self.pad, y: doc.renderRect.minY - Self.pad) }
    private func docPoint(_ e: NSEvent) -> CGPoint {
        let v = convert(e.locationInWindow, from: nil)
        return CGPoint(x: v.x + origin.x, y: v.y + origin.y)
    }

    // MARK: Desenho

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let page = CGRect(origin: CGPoint(x: Self.pad, y: Self.pad), size: doc.renderRect.size)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 18, color: NSColor.black.withAlphaComponent(0.28).cgColor)
        ctx.setFillColor(NSColor.white.cgColor); ctx.fill(page)
        ctx.restoreGState()
        ctx.saveGState(); ctx.clip(to: page); drawChecker(ctx, page); ctx.restoreGState()
        ctx.saveGState()
        ctx.translateBy(x: -origin.x, y: -origin.y)
        AnnotationRenderer.draw(doc, ctx: ctx, includeSelection: true)
        if doc.tool == .crop { drawCropOverlay(ctx) }
        ctx.restoreGState()
    }

    private func drawChecker(_ ctx: CGContext, _ r: CGRect) {
        let s: CGFloat = 8
        ctx.setFillColor(NSColor(white: 0.96, alpha: 1).cgColor); ctx.fill(r)
        ctx.translateBy(x: r.minX, y: r.minY)
        let bounds = CGRect(origin: .zero, size: r.size)
        ctx.setFillColor(NSColor(white: 0.88, alpha: 1).cgColor)
        var y: CGFloat = 0, row = 0
        while y < bounds.height {
            var x: CGFloat = row % 2 == 0 ? 0 : s
            while x < bounds.width { ctx.fill(CGRect(x: x, y: y, width: s, height: s)); x += s * 2 }
            y += s; row += 1
        }
    }

    private func drawCropOverlay(_ ctx: CGContext) {
        let img = doc.imageRect
        guard let c = doc.cropRect else {
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor); ctx.setLineDash(phase: 0, lengths: [6, 4]); ctx.stroke(img)
            return
        }
        let p = CGMutablePath(); p.addRect(img); p.addRect(c)
        ctx.addPath(p); ctx.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor); ctx.fillPath(using: .evenOdd)
        ctx.setStrokeColor(NSColor.white.cgColor); ctx.setLineWidth(1.5); ctx.stroke(c)
        // regra dos terços
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.4).cgColor); ctx.setLineWidth(0.5)
        for i in 1...2 {
            let fx = c.minX + c.width * CGFloat(i) / 3, fy = c.minY + c.height * CGFloat(i) / 3
            ctx.move(to: CGPoint(x: fx, y: c.minY)); ctx.addLine(to: CGPoint(x: fx, y: c.maxY))
            ctx.move(to: CGPoint(x: c.minX, y: fy)); ctx.addLine(to: CGPoint(x: c.maxX, y: fy))
        }
        ctx.strokePath()
        let label = "\(Int(c.width * doc.imageScale)) × \(Int(c.height * doc.imageScale))  ↩ aplicar · Esc cancelar" as NSString
        label.draw(at: CGPoint(x: c.minX + 6, y: c.minY + 6), withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white, .backgroundColor: NSColor.black.withAlphaComponent(0.6)])
    }

    // MARK: Mouse

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        commitTextEditing()
        let p = docPoint(e)
        dragStartedUndo = false

        if e.clickCount == 2, let hit = hitObject(p), hit.kind == .text { beginEditing(hit.id); return }

        // alças do selecionado têm prioridade em qualquer ferramenta
        if let sel = doc.selected,
           let h = AnnotationRenderer.handlePoints(sel).firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) <= 7 }) {
            drag = .handle(sel.id, h); return
        }

        switch doc.tool {
        case .select, .background:
            if let hit = hitObject(p) { doc.selectedID = hit.id; drag = .moving(hit.id, p) }
            else { doc.selectedID = nil; drag = .none }
        case .crop:
            drag = .cropping(p); doc.cropRect = CGRect(origin: p, size: .zero)
        case .text:
            if let hit = hitObject(p), hit.kind == .text { beginEditing(hit.id); return }
            doc.pushUndo()
            let o = Annotation(kind: .text, p1: p, p2: p, color: doc.color, width: doc.lineWidth, shadow: doc.shadow,
                               fontSize: doc.fontSize, textStyle: doc.textStyle)
            doc.objects.append(o)
            doc.selectedID = o.id
            beginEditing(o.id)
        case .counter:
            if let hit = hitObject(p), hit.kind == .counter { doc.selectedID = hit.id; drag = .moving(hit.id, p); return }
            doc.pushUndo()
            let o = Annotation(kind: .counter, p1: p, p2: p, color: doc.color, width: doc.lineWidth, shadow: doc.shadow,
                               fontSize: doc.fontSize, number: doc.nextCounter())
            doc.objects.append(o)
            doc.selectedID = o.id
            drag = .moving(o.id, p)
            dragStartedUndo = true
        default:
            // clicar em objeto existente com a mesma ferramenta → mover
            if let hit = hitObject(p), hit.kind == kind(for: doc.tool) { doc.selectedID = hit.id; drag = .moving(hit.id, p); break }
            doc.pushUndo()
            var o = Annotation(kind: kind(for: doc.tool), p1: p, p2: p, color: doc.color, width: doc.lineWidth, shadow: doc.shadow)
            o.redactStyle = doc.redactStyle
            o.inverse = doc.inverseArrow
            if o.isPath { o.points = [p] }
            doc.objects.append(o)
            doc.selectedID = o.id
            drag = .creating(o.id)
        }
        sync()
    }

    override func mouseDragged(with e: NSEvent) {
        var p = docPoint(e)
        switch drag {
        case .creating(let id):
            doc.update(id) { o in
                if o.isPath { o.points.append(p) }
                else {
                    if e.modifierFlags.contains(.shift) { p = constrained(from: o.p1, to: p, line: o.isLineLike) }
                    o.p2 = p
                }
            }
        case .moving(let id, let last):
            if !dragStartedUndo { doc.pushUndo(); dragStartedUndo = true }
            doc.update(id) { $0.offset(p.x - last.x, p.y - last.y) }
            drag = .moving(id, p)
        case .handle(let id, let idx):
            if !dragStartedUndo { doc.pushUndo(); dragStartedUndo = true }
            doc.update(id) { o in
                if o.isLineLike { if idx == 0 { o.p1 = p } else { o.p2 = p }; return }
                let r = o.rect
                let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
                o.p1 = corners[(idx + 2) % 4]   // canto oposto fica fixo
                o.p2 = p
            }
        case .cropping(let start):
            var r = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
            r = r.intersection(doc.imageRect)
            doc.cropRect = r
        case .none: break
        }
        sync()
    }

    override func mouseUp(with e: NSEvent) {
        if case .creating(let id) = drag, let o = doc.objects.first(where: { $0.id == id }) {
            let tooSmall = o.isPath ? o.points.count < 2 : hypot(o.p2.x - o.p1.x, o.p2.y - o.p1.y) < 3
            if tooSmall { doc.objects.removeAll { $0.id == id }; doc.selectedID = nil }
        }
        drag = .none
        sync()
    }

    private func constrained(from a: CGPoint, to p: CGPoint, line: Bool) -> CGPoint {
        let dx = p.x - a.x, dy = p.y - a.y
        if line {
            let ang = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            let len = hypot(dx, dy)
            return CGPoint(x: a.x + cos(ang) * len, y: a.y + sin(ang) * len)
        }
        let m = max(abs(dx), abs(dy))
        return CGPoint(x: a.x + (dx < 0 ? -m : m), y: a.y + (dy < 0 ? -m : m))
    }

    private func kind(for t: ToolKind) -> Annotation.Kind {
        switch t {
        case .rectangle: return .rect
        case .filledRect: return .filledRect
        case .ellipse: return .ellipse
        case .line: return .line
        case .arrow: return .arrow
        case .pencil: return .pencil
        case .highlighter: return .highlighter
        case .text: return .text
        case .counter: return .counter
        case .redact: return .redact
        case .spotlight: return .spotlight
        default: return .rect
        }
    }

    private func hitObject(_ p: CGPoint) -> Annotation? { doc.objects.reversed().first { $0.hitTest(p) } }

    // MARK: Edição de texto

    private func beginEditing(_ id: UUID) {
        guard let o = doc.objects.first(where: { $0.id == id }) else { return }
        editingID = id
        doc.selectedID = id
        let tf = NSTextField(string: o.text)
        tf.font = Annotation.font(o.fontSize)
        tf.textColor = o.textStyle == .box ? AnnotationRenderer.contrastColor(o.color) : o.color
        tf.backgroundColor = o.textStyle == .box ? o.color : NSColor.white.withAlphaComponent(0.85)
        tf.drawsBackground = true
        tf.isBordered = false
        tf.focusRingType = .none
        tf.delegate = self
        tf.placeholderString = "Texto"
        let size = o.textSize()
        tf.frame = CGRect(x: o.p1.x - origin.x, y: o.p1.y - origin.y, width: max(160, size.width + 40), height: size.height + 6)
        addSubview(tf)
        window?.makeFirstResponder(tf)
        editor = tf
        doc.update(id) { $0.text = "" } // oculta o desenho enquanto edita
        if !o.text.isEmpty { tf.stringValue = o.text }
        needsDisplay = true
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let tf = editor else { return }
        let s = (tf.stringValue as NSString).size(withAttributes: [.font: tf.font!])
        tf.setFrameSize(CGSize(width: max(160, s.width + 40), height: max(tf.frame.height, s.height + 6)))
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.insertNewline(_:)) && !NSEvent.modifierFlags.contains(.shift) {
            commitTextEditing(); return true
        }
        if sel == #selector(NSResponder.cancelOperation(_:)) { commitTextEditing(); return true }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) { commitTextEditing() }

    func commitTextEditing() {
        guard let tf = editor, let id = editingID else { return }
        let text = tf.stringValue
        editor = nil; editingID = nil
        tf.removeFromSuperview()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            doc.objects.removeAll { $0.id == id }
            doc.selectedID = nil
        } else {
            doc.update(id) { $0.text = text }
            doc.dirty = true
        }
        window?.makeFirstResponder(self)
        sync()
    }

    // MARK: Teclado

    override func keyDown(with e: NSEvent) {
        let flags = e.modifierFlags.intersection([.command, .option, .control, .shift])
        let chars = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .control {                                                 // ⌃C / ⌃S também valem
            if chars == "c" { onCommand("copyClose"); return }
            if chars == "s" { onCommand("saveClose"); return }
        }
        if flags.contains(.command) {
            switch chars {
            case "c" where !flags.contains(.shift): onCommand("copyClose"); return
            case "s": onCommand(flags.contains(.shift) ? "saveAs" : "saveClose"); return
            case "d": doc.duplicateSelected(); sync(); return
            case "=", "+": onCommand("zoomIn"); return
            case "-": onCommand("zoomOut"); return
            case "0": onCommand("zoomActual"); return
            default: super.keyDown(with: e); return
            }
        }
        switch e.keyCode {
        case 51, 117: doc.deleteSelected(); sync(); return                       // delete
        case 53:                                                               // esc
            if doc.cropRect != nil { doc.cropRect = nil } else { doc.selectedID = nil }
            sync(); return
        case 36, 76: if doc.tool == .crop { doc.applyCrop(); sync() }; return    // return
        case 123, 124, 125, 126:
            guard let id = doc.selectedID else { return }
            let d: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
            doc.pushUndo()
            doc.update(id) { o in
                switch e.keyCode { case 123: o.offset(-d, 0); case 124: o.offset(d, 0); case 125: o.offset(0, d); default: o.offset(0, -d) }
            }
            sync(); return
        default: break
        }
        if flags.isEmpty || flags == .shift, let t = ToolKind.from(key: chars) {
            selectTool(t)
            return
        }
        super.keyDown(with: e)
    }

    func selectTool(_ t: ToolKind) {
        if t == .background {
            if doc.tool == .background { doc.background.enabled.toggle() } else { doc.background.enabled = true }
        }
        doc.tool = t
        if t != .crop { doc.cropRect = nil }
        sync()
    }

    // Itens do menu Editar
    @objc func undo(_ sender: Any?) { doc.undo(); sync() }
    @objc func redo(_ sender: Any?) { doc.redo(); sync() }
    @objc func copy(_ sender: Any?) { onCommand("copyClose") }   // ⌘C: copia com anotações e fecha
    @objc func delete(_ sender: Any?) { doc.deleteSelected(); sync() }
    @objc override func selectAll(_ sender: Any?) { doc.tool = .select; sync() }

    override func magnify(with event: NSEvent) { onCommand(event.magnification > 0 ? "zoomIn" : "zoomOut") }
}

/// Mantém o documento centralizado quando menor que a área visível.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposed)
        guard let doc = documentView else { return r }
        if r.width > doc.frame.width { r.origin.x = (doc.frame.width - r.width) / 2 }
        if r.height > doc.frame.height { r.origin.y = (doc.frame.height - r.height) / 2 }
        return r
    }
}
