import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Desenha o documento num contexto já em "espaço do documento" (pontos, eixo Y para baixo).
/// O mesmo código serve para a tela (CanvasView) e para exportação.
enum AnnotationRenderer {
    static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    static func drawImage(_ img: CGImage, in r: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    static func draw(_ doc: AnnotateDocument, ctx: CGContext, includeSelection: Bool) {
        let canvas = doc.canvasRect
        let bg = doc.background

        if bg.enabled { drawBackground(bg, in: doc.renderRect, ctx: ctx) }

        ctx.saveGState()
        if bg.enabled {
            let path = CGPath(roundedRect: canvas, cornerWidth: bg.cornerRadius, cornerHeight: bg.cornerRadius, transform: nil)
            if bg.shadow {
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 36, color: NSColor.black.withAlphaComponent(0.35).cgColor)
                ctx.addPath(path); ctx.setFillColor(NSColor.white.cgColor); ctx.fillPath()
                ctx.restoreGState()
            }
            ctx.addPath(path); ctx.clip()
            if canvas != doc.imageRect { ctx.setFillColor(NSColor.white.cgColor); ctx.fill(canvas) }
        }

        ctx.interpolationQuality = .high
        drawImage(doc.baseImage, in: doc.imageRect, ctx: ctx)

        let shown = doc.objects.filter { !$0.hidden }
        for o in shown where o.kind == .redact { drawRedaction(o, doc: doc, ctx: ctx) }

        let spots = shown.filter { $0.kind == .spotlight }
        if !spots.isEmpty {
            let p = CGMutablePath()
            p.addRect(canvas)
            for s in spots { p.addRoundedRect(in: s.rect, cornerWidth: 8, cornerHeight: 8, transform: rotationTransform(s)) }
            ctx.addPath(p)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.fillPath(using: .evenOdd)
        }

        for o in shown where o.kind != .redact && o.kind != .spotlight {
            if o.rotation != 0 && !o.isLineLike {
                ctx.saveGState(); ctx.concatenate(rotationTransform(o)); drawObject(o, ctx: ctx); ctx.restoreGState()
            } else {
                drawObject(o, ctx: ctx)
            }
        }
        ctx.restoreGState()

        if includeSelection, let sel = doc.selected { drawSelection(sel, ctx: ctx) }
    }

    /// Gira em volta do centro da caixa do objeto.
    static func rotationTransform(_ o: Annotation) -> CGAffineTransform {
        guard o.rotation != 0, !o.isLineLike else { return .identity }
        let c = o.center
        return CGAffineTransform(translationX: c.x, y: c.y).rotated(by: o.rotation).translatedBy(x: -c.x, y: -c.y)
    }

    // MARK: Fundo

    static func drawBackground(_ bg: BackgroundSettings, in r: CGRect, ctx: CGContext) {
        switch bg.fill {
        case .none: return
        case .solid(let c): ctx.setFillColor(c.cgColor); ctx.fill(r)
        case .gradient(let i):
            let pair = BackgroundSettings.gradients[i % BackgroundSettings.gradients.count]
            let cs = [NSColor(hex: pair.0)!.cgColor, NSColor(hex: pair.1)!.cgColor] as CFArray
            if let g = CGGradient(colorsSpace: ImageOps.sRGB, colors: cs, locations: [0, 1]) {
                ctx.saveGState(); ctx.clip(to: r)
                ctx.drawLinearGradient(g, start: CGPoint(x: r.minX, y: r.minY), end: CGPoint(x: r.maxX, y: r.maxY), options: [])
                ctx.restoreGState()
            }
        case .wallpaper:
            if let img = ImageOps.desktopWallpaper(for: NSScreen.main ?? NSScreen.screens[0]),
               let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let s = max(r.width / CGFloat(cg.width), r.height / CGFloat(cg.height))
                let w = CGFloat(cg.width) * s, h = CGFloat(cg.height) * s
                ctx.saveGState(); ctx.clip(to: r)
                drawImage(cg, in: CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h), ctx: ctx)
                ctx.restoreGState()
            }
        }
    }

    // MARK: Ocultação (redaction)

    static func drawRedaction(_ o: Annotation, doc: AnnotateDocument, ctx: CGContext) {
        // girado: recorta no polígono e processa o retângulo que o envolve
        let poly = CGMutablePath()
        poly.addRect(o.rect, transform: rotationTransform(o))
        let r = (o.rotation == 0 ? o.rect : poly.boundingBox).intersection(doc.imageRect)
        guard r.width > 1, r.height > 1 else { return }
        if o.redactStyle == .blackout {
            ctx.addPath(poly); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath(); return
        }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.addPath(poly); ctx.clip()
        let key = "\(o.redactStyle.rawValue)-\(r.debugDescription)"
        let img: CGImage
        if let c = doc.redactCache[key] { img = c }
        else {
            guard let made = redactedImage(doc.baseImage, rectPx: r.applying(CGAffineTransform(scaleX: doc.imageScale, y: doc.imageScale)), style: o.redactStyle) else { return }
            doc.redactCache[key] = made
            img = made
        }
        drawImage(img, in: r, ctx: ctx)
    }

    static func redactedImage(_ base: CGImage, rectPx: CGRect, style: RedactStyle) -> CGImage? {
        let h = CGFloat(base.height)
        let ciRect = CGRect(x: rectPx.minX, y: h - rectPx.maxY, width: rectPx.width, height: rectPx.height).integral
        let src = CIImage(cgImage: base).cropped(to: ciRect).clampedToExtent()
        let block = max(10, min(ciRect.width, ciRect.height) / 8)
        var out: CIImage
        switch style {
        case .pixelate:
            let f = CIFilter.pixellate(); f.inputImage = src; f.scale = Float(block); f.center = ciRect.origin
            out = f.outputImage ?? src
        case .blur:
            let f = CIFilter.gaussianBlur(); f.inputImage = src; f.radius = Float(max(8, block * 0.8))
            out = f.outputImage ?? src
        case .secureBlur:
            // pixeliza antes de desfocar: impede recuperar o conteúdo revertendo o blur
            let p = CIFilter.pixellate(); p.inputImage = src; p.scale = Float(block * 1.4); p.center = ciRect.origin
            let b = CIFilter.gaussianBlur(); b.inputImage = p.outputImage?.clampedToExtent(); b.radius = Float(block)
            out = b.outputImage ?? src
        case .blackout:
            return nil
        }
        return ciContext.createCGImage(out.cropped(to: ciRect), from: ciRect)
    }

    // MARK: Objetos

    static func applyShadow(_ on: Bool, ctx: CGContext) {
        guard on else { return }
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 6, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    }

    static func smoothPath(_ pts: [CGPoint], smooth: Bool) -> CGPath {
        let p = CGMutablePath()
        guard let first = pts.first else { return p }
        p.move(to: first)
        if pts.count < 3 || !smooth {
            pts.dropFirst().forEach { p.addLine(to: $0) }
            if pts.count == 1 { p.addLine(to: CGPoint(x: first.x + 0.1, y: first.y)) }
            return p
        }
        for i in 1..<(pts.count - 1) {
            let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
            p.addQuadCurve(to: mid, control: pts[i])
        }
        p.addLine(to: pts[pts.count - 1])
        return p
    }

    static func drawObject(_ o: Annotation, ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let cg = o.color.cgColor

        switch o.kind {
        case .rect:
            applyShadow(o.shadow, ctx: ctx)
            ctx.setStrokeColor(cg); ctx.setLineWidth(o.width)
            ctx.addPath(CGPath(roundedRect: o.rect, cornerWidth: min(o.width, o.rect.width / 2), cornerHeight: min(o.width, o.rect.height / 2), transform: nil))
            ctx.strokePath()
        case .filledRect:
            applyShadow(o.shadow, ctx: ctx)
            ctx.setFillColor(cg)
            ctx.addPath(CGPath(roundedRect: o.rect, cornerWidth: 4, cornerHeight: 4, transform: nil)); ctx.fillPath()
        case .ellipse:
            applyShadow(o.shadow, ctx: ctx)
            ctx.setStrokeColor(cg); ctx.setLineWidth(o.width); ctx.strokeEllipse(in: o.rect)
        case .line:
            applyShadow(o.shadow, ctx: ctx)
            ctx.setStrokeColor(cg); ctx.setLineWidth(o.width)
            ctx.move(to: o.p1); ctx.addLine(to: o.p2); ctx.strokePath()
        case .arrow:
            applyShadow(o.shadow, ctx: ctx)
            drawArrow(from: o.inverse ? o.p2 : o.p1, to: o.inverse ? o.p1 : o.p2, width: o.width, color: cg, ctx: ctx)
        case .pencil:
            applyShadow(o.shadow, ctx: ctx)
            ctx.setStrokeColor(cg); ctx.setLineWidth(o.width)
            ctx.addPath(smoothPath(o.points, smooth: Prefs.bool(PK.annotateSmoothDrawing))); ctx.strokePath()
        case .highlighter:
            // cor viva e translúcida; um único traço, então as voltas não escurecem
            ctx.setStrokeColor(o.color.withAlphaComponent(0.45).cgColor); ctx.setLineWidth(o.width * 4)
            ctx.setLineCap(.round); ctx.setLineJoin(.round)
            ctx.addPath(smoothPath(o.points, smooth: true)); ctx.strokePath()
        case .text:
            drawText(o, ctx: ctx)
        case .counter:
            applyShadow(o.shadow, ctx: ctx)
            let r = o.counterRadius
            let circle = CGRect(x: o.p1.x - r, y: o.p1.y - r, width: r * 2, height: r * 2)
            ctx.setFillColor(cg); ctx.fillEllipse(in: circle)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            let s = "\(o.number)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: Annotation.font(r * 1.1, TextFormat()), .foregroundColor: NSColor.white]
            let sz = s.size(withAttributes: attrs)
            s.draw(at: CGPoint(x: o.p1.x - sz.width / 2, y: o.p1.y - sz.height / 2), withAttributes: attrs)
        case .redact, .spotlight:
            break
        }
    }

    static func drawArrow(from a: CGPoint, to b: CGPoint, width w: CGFloat, color: CGColor, ctx: CGContext) {
        let angle = atan2(b.y - a.y, b.x - a.x)
        let len = hypot(b.x - a.x, b.y - a.y)
        let headLen = min(max(14, w * 4), len * 0.6)
        let headW = headLen * 0.9
        let base = CGPoint(x: b.x - cos(angle) * headLen * 0.85, y: b.y - sin(angle) * headLen * 0.85)
        ctx.setStrokeColor(color); ctx.setFillColor(color); ctx.setLineWidth(w)
        ctx.move(to: a); ctx.addLine(to: base); ctx.strokePath()
        let back = CGPoint(x: b.x - cos(angle) * headLen, y: b.y - sin(angle) * headLen)
        let perp = CGPoint(x: -sin(angle) * headW / 2, y: cos(angle) * headW / 2)
        ctx.move(to: b)
        ctx.addLine(to: CGPoint(x: back.x + perp.x, y: back.y + perp.y))
        ctx.addLine(to: CGPoint(x: back.x - perp.x, y: back.y - perp.y))
        ctx.closePath(); ctx.fillPath()
    }

    static func drawText(_ o: Annotation, ctx: CGContext) {
        guard !o.text.isEmpty else { return }
        let s = o.displayText as NSString
        let size = o.textSize()
        let frame = CGRect(origin: o.p1, size: CGSize(width: o.wrapWidth, height: size.height))
        switch o.textStyle {
        case .box:
            applyShadow(o.shadow, ctx: ctx)
            let bw = o.format.align == .left ? size.width : o.wrapWidth
            let box = CGRect(x: o.p1.x - 10, y: o.p1.y - 10, width: bw + 20, height: size.height + 20)
            ctx.setFillColor(o.color.cgColor)
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: 8, cornerHeight: 8, transform: nil)); ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            s.draw(with: frame, options: [.usesLineFragmentOrigin], attributes: o.textAttributes(color: contrastColor(o.color)))
        case .outline:
            applyShadow(o.shadow, ctx: ctx)
            var a = o.textAttributes(color: .white)
            a[.strokeColor] = o.color; a[.strokeWidth] = -4.0
            s.draw(with: frame, options: [.usesLineFragmentOrigin], attributes: a)
        case .plain:
            applyShadow(o.shadow, ctx: ctx)
            s.draw(with: frame, options: [.usesLineFragmentOrigin], attributes: o.textAttributes(color: o.color))
        }
    }

    static func contrastColor(_ c: NSColor) -> NSColor {
        let s = c.usingColorSpace(.sRGB) ?? c
        let l = 0.299 * s.redComponent + 0.587 * s.greenComponent + 0.114 * s.blueComponent
        return l > 0.6 ? .black : .white
    }

    // MARK: Seleção

    /// Alças em coordenadas do documento (já giradas).
    /// 0-3: cantos (redimensiona) · 4/5: laterais do texto (largura) · 6: girar · linhas: 0/1 nas pontas.
    static func handles(_ o: Annotation) -> [(i: Int, p: CGPoint)] {
        if o.isLineLike { return [(0, o.p1), (1, o.p2)] }
        let b = o.selectionBox, c = CGPoint(x: b.midX, y: b.midY), a = o.rotation
        var out: [(i: Int, p: CGPoint)] = [
            CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY),
        ].enumerated().map { (i: $0.offset, p: $0.element.rotated(around: c, by: a)) }
        if o.kind == .text {
            out.append((4, CGPoint(x: b.minX, y: c.y).rotated(around: c, by: a)))
            out.append((5, CGPoint(x: b.maxX, y: c.y).rotated(around: c, by: a)))
        }
        out.append((6, CGPoint(x: c.x, y: b.minY - 22).rotated(around: c, by: a)))
        return out
    }

    static func drawSelection(_ o: Annotation, ctx: CGContext) {
        // texto vazio é o que está sendo editado: a moldura fica em volta do campo
        if o.hidden || (o.kind == .text && o.text.isEmpty) { return }
        let accent = NSColor.controlAccentColor.cgColor, white = NSColor.white.cgColor
        ctx.saveGState()
        ctx.setStrokeColor(accent)
        ctx.setLineWidth(1)
        if !o.isLineLike {
            let b = o.selectionBox, c = CGPoint(x: b.midX, y: b.midY)
            ctx.saveGState()
            ctx.translateBy(x: c.x, y: c.y); ctx.rotate(by: o.rotation); ctx.translateBy(x: -c.x, y: -c.y)
            ctx.stroke(b)
            ctx.move(to: CGPoint(x: c.x, y: b.minY)); ctx.addLine(to: CGPoint(x: c.x, y: b.minY - 22)); ctx.strokePath()
            ctx.restoreGState()
        }
        for h in handles(o) {
            if !o.isLineLike && (h.i == 4 || h.i == 5) {
                // lateral do texto: pílula vertical (muda só a largura)
                ctx.saveGState()
                ctx.translateBy(x: h.p.x, y: h.p.y); ctx.rotate(by: o.rotation)
                ctx.addPath(CGPath(roundedRect: CGRect(x: -3, y: -7, width: 6, height: 14), cornerWidth: 3, cornerHeight: 3, transform: nil))
                ctx.setFillColor(white); ctx.drawPath(using: .fillStroke)
                ctx.restoreGState()
            } else if !o.isLineLike && h.i == 6 {
                let r = CGRect(x: h.p.x - 5, y: h.p.y - 5, width: 10, height: 10)
                ctx.setFillColor(accent); ctx.fillEllipse(in: r)
                ctx.setStrokeColor(white); ctx.strokeEllipse(in: r); ctx.setStrokeColor(accent)
            } else {
                let r = CGRect(x: h.p.x - 4.5, y: h.p.y - 4.5, width: 9, height: 9)
                ctx.setFillColor(white); ctx.fillEllipse(in: r); ctx.strokeEllipse(in: r)
            }
        }
        ctx.restoreGState()
    }

    /// Borda contínua com uma bolinha em cada canto (seleção de texto, só visual).
    static func drawCornerBox(_ r: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(r)
        for p in [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)] {
            let h = CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)
            ctx.setFillColor(NSColor.white.cgColor); ctx.fillEllipse(in: h)
            ctx.strokeEllipse(in: h)
        }
        ctx.restoreGState()
    }

    // MARK: Exportação

    /// Renderiza o documento final (sem seleção) em pixels.
    static func render(_ doc: AnnotateDocument) -> CGImage? {
        let rr = doc.renderRect
        let s = doc.imageScale
        guard let ctx = ImageOps.context(width: Int((rr.width * s).rounded()), height: Int((rr.height * s).rounded())) else { return nil }
        ctx.translateBy(x: 0, y: rr.height * s)
        ctx.scaleBy(x: s, y: -s)
        ctx.translateBy(x: -rr.minX, y: -rr.minY)
        let ns = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        draw(doc, ctx: ctx, includeSelection: false)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}
