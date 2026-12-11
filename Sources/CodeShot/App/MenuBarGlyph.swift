import AppKit

/// Ícone da barra de menus: o "print" inclinado com o traço de marcador do ícone do app,
/// em silhueta. É template, então o macOS pinta de preto/branco conforme o tema e o realce.
enum MenuBarGlyph {
    static let image: NSImage = {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: ctx)
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "CodeShot"
        return img
    }()

    /// Desenha num quadro de 18 × 18 pt (origem embaixo à esquerda).
    static func draw(in ctx: CGContext) {
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // cartão inclinado (contorno) com faixa de título
        ctx.saveGState()
        ctx.translateBy(x: 8.4, y: 10.0)
        ctx.rotate(by: 0.16)
        let card = CGRect(x: -6.0, y: -4.1, width: 12.0, height: 8.2)
        ctx.addPath(CGPath(roundedRect: card, cornerWidth: 1.8, cornerHeight: 1.8, transform: nil))
        ctx.setLineWidth(1.25)
        ctx.strokePath()
        for i in 0..<3 {   // três pontinhos de janela
            ctx.fillEllipse(in: CGRect(x: card.minX + 1.5 + CGFloat(i) * 1.7, y: card.maxY - 2.4, width: 1.1, height: 1.1))
        }
        ctx.restoreGState()

        // traço do marcador: abre um vão no cartão e depois é desenhado por cima
        let swoosh = CGMutablePath()
        swoosh.move(to: CGPoint(x: 2.0, y: 3.6))
        swoosh.addCurve(to: CGPoint(x: 8.6, y: 3.9), control1: CGPoint(x: 3.6, y: 1.9), control2: CGPoint(x: 6.4, y: 2.0))
        swoosh.addCurve(to: CGPoint(x: 13.4, y: 8.8), control1: CGPoint(x: 10.8, y: 5.8), control2: CGPoint(x: 11.8, y: 7.8))
        ctx.saveGState()
        ctx.setBlendMode(.clear)
        ctx.addPath(swoosh)
        ctx.setLineWidth(4.2)
        ctx.strokePath()
        ctx.restoreGState()
        ctx.addPath(swoosh)
        ctx.setLineWidth(1.9)
        ctx.strokePath()

        // brilho de 4 pontas na ponta do traço
        let p = CGPoint(x: 15.2, y: 13.8), s: CGFloat = 2.5, k = s * 0.2
        let sp = CGMutablePath()
        sp.move(to: CGPoint(x: p.x, y: p.y + s))
        sp.addQuadCurve(to: CGPoint(x: p.x + s, y: p.y), control: CGPoint(x: p.x + k, y: p.y + k))
        sp.addQuadCurve(to: CGPoint(x: p.x, y: p.y - s), control: CGPoint(x: p.x + k, y: p.y - k))
        sp.addQuadCurve(to: CGPoint(x: p.x - s, y: p.y), control: CGPoint(x: p.x - k, y: p.y - k))
        sp.addQuadCurve(to: CGPoint(x: p.x, y: p.y + s), control: CGPoint(x: p.x - k, y: p.y + k))
        ctx.saveGState()
        ctx.setBlendMode(.clear)
        ctx.addPath(sp.copy(strokingWithWidth: 1.6, lineCap: .round, lineJoin: .round, miterLimit: 4))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(sp)
        ctx.fillPath()
    }
}
