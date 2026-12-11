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

        for o in doc.objects where o.kind == .redact { drawRedaction(o, doc: doc, ctx: ctx) }

        let spots = doc.objects.filter { $0.kind == .spotlight }
        if !spots.isEmpty {
            let p = CGMutablePath()
            p.addRect(canvas)
            for s in spots { p.addRoundedRect(in: s.rect, cornerWidth: 8, cornerHeight: 8) }
            ctx.addPath(p)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.fillPath(using: .evenOdd)
        }

        for o in doc.objects where o.kind != .redact && o.kind != .spotlight { drawObject(o, ctx: ctx) }
        ctx.restoreGState()

        if includeSelection {
            if let sel = doc.selected { drawSelection(sel, ctx: ctx) }
            for o in doc.objects where includeSelection && (o.kind == .spotlight || o.kind == .redact) && o.id == doc.selectedID {
                drawSelection(o, ctx: ctx)
            }
        }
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
        let r = o.rect.intersection(doc.imageRect)
        guard r.width > 1, r.height > 1 else { return }
        if o.redactStyle == .blackout {
            ctx.setFillColor(NSColor.black.cgColor); ctx.fill(r); return
        }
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
            ctx.setBlendMode(.multiply)
            ctx.setStrokeColor(o.color.withAlphaComponent(0.4).cgColor); ctx.setLineWidth(o.width * 4)
            ctx.setLineCap(.square)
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
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: r * 1.1, weight: .bold), .foregroundColor: NSColor.white]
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
        let font = Annotation.font(o.fontSize)
        let s = o.text as NSString
        let size = o.textSize()
        switch o.textStyle {
        case .box:
            applyShadow(o.shadow, ctx: ctx)
            let box = CGRect(x: o.p1.x - 10, y: o.p1.y - 10, width: size.width + 20, height: size.height + 20)
            ctx.setFillColor(o.color.cgColor)
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: 8, cornerHeight: 8, transform: nil)); ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            s.draw(with: CGRect(origin: o.p1, size: size), options: [.usesLineFragmentOrigin],
                   attributes: [.font: font, .foregroundColor: contrastColor(o.color)])
        case .outline:
            applyShadow(o.shadow, ctx: ctx)
            s.draw(with: CGRect(origin: o.p1, size: size), options: [.usesLineFragmentOrigin],
                   attributes: [.font: font, .foregroundColor: NSColor.white, .strokeColor: o.color, .strokeWidth: -4.0])
        case .plain:
            applyShadow(o.shadow, ctx: ctx)
            s.draw(with: CGRect(origin: o.p1, size: size), options: [.usesLineFragmentOrigin],
                   attributes: [.font: font, .foregroundColor: o.color])
        }
    }

    static func contrastColor(_ c: NSColor) -> NSColor {
        let s = c.usingColorSpace(.sRGB) ?? c
        let l = 0.299 * s.redComponent + 0.587 * s.greenComponent + 0.114 * s.blueComponent
        return l > 0.6 ? .black : .white
    }

    // MARK: Seleção

    static func handlePoints(_ o: Annotation) -> [CGPoint] {
        if o.isLineLike { return [o.p1, o.p2] }
        if o.isRectLike { let r = o.rect; return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)] }
        return []
    }

    static func drawSelection(_ o: Annotation, ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        if !o.isLineLike { ctx.stroke(o.bounds().insetBy(dx: -3, dy: -3)) }
        ctx.setLineDash(phase: 0, lengths: [])
        for p in handlePoints(o) {
            let h = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
            ctx.setFillColor(NSColor.white.cgColor); ctx.fillEllipse(in: h)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor); ctx.strokeEllipse(in: h)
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
