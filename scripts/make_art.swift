// Gera arte original do pacote (sem ativos de terceiros):
//   swift scripts/make_art.swift icon <saida.iconset>
//   swift scripts/make_art.swift dmg  <saida.png>
import AppKit

func bitmap(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> Data {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(ctx)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func gradient(_ hexes: [UInt32], _ alphas: [CGFloat]? = nil, _ locs: [CGFloat]) -> CGGradient {
    let cols = hexes.enumerated().map { color($0.element, alphas?[$0.offset] ?? 1) }
    return CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: cols as CFArray, locations: locs)!
}

/// Ícone original: "print" de vidro flutuando, levemente inclinado, riscado por um traço
/// orgânico de marcador azul-claro (anotação) com um brilho — sobre squircle roxo.
func drawIcon(_ ctx: CGContext, _ s: CGFloat) {
    let inset = s * 0.098
    let r = CGRect(x: inset, y: inset * 1.08, width: s - inset * 2, height: s - inset * 2)
    let squircle = CGPath(roundedRect: r, cornerWidth: r.width * 0.225, cornerHeight: r.width * 0.225, transform: nil)

    // sombra do ícone
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.014), blur: s * 0.035, color: color(0x1E0A4A, 0.5))
    ctx.addPath(squircle); ctx.setFillColor(color(0x4C1D95)); ctx.fillPath()
    ctx.restoreGState()

    // fundo roxo rico + brilho ciano no canto inferior direito
    ctx.saveGState()
    ctx.addPath(squircle); ctx.clip()
    ctx.drawLinearGradient(gradient([0x9F7AFF, 0x7C3AED, 0x5B21B6, 0x3B0F8C], nil, [0, 0.35, 0.75, 1]),
                           start: CGPoint(x: r.minX, y: r.maxY), end: CGPoint(x: r.maxX, y: r.minY), options: [])
    ctx.drawRadialGradient(gradient([0x6EE7FF, 0x6EE7FF], [0.55, 0], [0, 1]),
                           startCenter: CGPoint(x: r.maxX - r.width * 0.1, y: r.minY + r.height * 0.08), startRadius: 0,
                           endCenter: CGPoint(x: r.maxX - r.width * 0.1, y: r.minY + r.height * 0.08), endRadius: r.width * 0.62, options: [])
    ctx.drawRadialGradient(gradient([0xFFFFFF, 0xFFFFFF], [0.28, 0], [0, 1]),
                           startCenter: CGPoint(x: r.minX + r.width * 0.22, y: r.maxY - r.height * 0.1), startRadius: 0,
                           endCenter: CGPoint(x: r.minX + r.width * 0.22, y: r.maxY - r.height * 0.1), endRadius: r.width * 0.6, options: [])
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(squircle); ctx.clip()
    ctx.addPath(squircle); ctx.setStrokeColor(color(0xFFFFFF, 0.3)); ctx.setLineWidth(s * 0.006); ctx.strokePath()
    ctx.restoreGState()

    let c = CGPoint(x: r.midX, y: r.midY)

    // cartão de vidro ("o print"), inclinado
    ctx.saveGState()
    ctx.translateBy(x: c.x + r.width * 0.02, y: c.y + r.height * 0.03)
    ctx.rotate(by: 0.16)
    let cw = r.width * 0.6, ch = r.width * 0.44
    let card = CGRect(x: -cw / 2, y: -ch / 2, width: cw, height: ch)
    let cardPath = CGPath(roundedRect: card, cornerWidth: s * 0.05, cornerHeight: s * 0.05, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.025), blur: s * 0.06, color: color(0x1E0A4A, 0.55))
    ctx.addPath(cardPath); ctx.setFillColor(color(0xFFFFFF)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(cardPath); ctx.clip()
    ctx.drawLinearGradient(gradient([0xFFFFFF, 0xF1EBFF, 0xE4F7FF], nil, [0, 0.6, 1]),
                           start: CGPoint(x: card.minX, y: card.maxY), end: CGPoint(x: card.maxX, y: card.minY), options: [])
    // "conteúdo" suave: faixa superior e blocos arredondados
    ctx.setFillColor(color(0xC9B8FF, 0.55))
    ctx.fill(CGRect(x: card.minX, y: card.maxY - ch * 0.17, width: cw, height: ch * 0.17))
    for (k, dot) in [0xFF8FB1, 0xFFD27A, 0x8EE6B5].enumerated() {
        let d = ch * 0.07
        ctx.setFillColor(color(UInt32(dot)))
        ctx.fillEllipse(in: CGRect(x: card.minX + ch * 0.08 + CGFloat(k) * d * 1.6, y: card.maxY - ch * 0.085 - d / 2, width: d, height: d))
    }
    ctx.setFillColor(color(0xB9A6F7, 0.5))
    let lineH = ch * 0.07
    for (k, wf) in [0.62, 0.78, 0.48].enumerated() {
        let y = card.maxY - ch * 0.32 - CGFloat(k) * lineH * 2
        ctx.addPath(CGPath(roundedRect: CGRect(x: card.minX + cw * 0.1, y: y, width: cw * 0.8 * wf, height: lineH),
                           cornerWidth: lineH / 2, cornerHeight: lineH / 2, transform: nil))
        ctx.fillPath()
    }
    ctx.restoreGState()
    ctx.addPath(cardPath); ctx.setStrokeColor(color(0xFFFFFF, 0.9)); ctx.setLineWidth(s * 0.006); ctx.strokePath()
    ctx.restoreGState()

    // traço orgânico de marcador (anotação), gradiente azul-claro → ciano
    let sw = CGMutablePath()
    sw.move(to: CGPoint(x: r.minX + r.width * 0.16, y: r.minY + r.height * 0.3))
    sw.addCurve(to: CGPoint(x: r.minX + r.width * 0.55, y: r.minY + r.height * 0.36),
                control1: CGPoint(x: r.minX + r.width * 0.28, y: r.minY + r.height * 0.18),
                control2: CGPoint(x: r.minX + r.width * 0.42, y: r.minY + r.height * 0.22))
    sw.addCurve(to: CGPoint(x: r.minX + r.width * 0.8, y: r.minY + r.height * 0.62),
                control1: CGPoint(x: r.minX + r.width * 0.68, y: r.minY + r.height * 0.5),
                control2: CGPoint(x: r.minX + r.width * 0.7, y: r.minY + r.height * 0.6))
    let stroke = sw.copy(strokingWithWidth: s * 0.062, lineCap: .round, lineJoin: .round, miterLimit: 10)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.025, color: color(0x1E0A4A, 0.45))
    ctx.addPath(stroke); ctx.setFillColor(color(0x7DD3FC)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(stroke); ctx.clip()
    ctx.drawLinearGradient(gradient([0xA5F3FC, 0x67E8F9, 0x38BDF8], nil, [0, 0.5, 1]),
                           start: CGPoint(x: r.minX + r.width * 0.16, y: r.minY + r.height * 0.3),
                           end: CGPoint(x: r.minX + r.width * 0.8, y: r.minY + r.height * 0.62), options: [])
    // reflexo no traço
    var shift = CGAffineTransform(translationX: -s * 0.006, y: s * 0.012)
    ctx.addPath(sw.copy(strokingWithWidth: s * 0.016, lineCap: .round, lineJoin: .round, miterLimit: 10).copy(using: &shift)!)
    ctx.setFillColor(color(0xFFFFFF, 0.55)); ctx.fillPath()
    ctx.restoreGState()

    // brilho de 4 pontas (curvas suaves)
    func sparkle(_ p: CGPoint, _ size: CGFloat, _ alpha: CGFloat) {
        let k = size * 0.18
        let sp = CGMutablePath()
        sp.move(to: CGPoint(x: p.x, y: p.y + size))
        sp.addQuadCurve(to: CGPoint(x: p.x + size, y: p.y), control: CGPoint(x: p.x + k, y: p.y + k))
        sp.addQuadCurve(to: CGPoint(x: p.x, y: p.y - size), control: CGPoint(x: p.x + k, y: p.y - k))
        sp.addQuadCurve(to: CGPoint(x: p.x - size, y: p.y), control: CGPoint(x: p.x - k, y: p.y - k))
        sp.addQuadCurve(to: CGPoint(x: p.x, y: p.y + size), control: CGPoint(x: p.x - k, y: p.y + k))
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: s * 0.03, color: color(0xA5F3FC, 0.9))
        ctx.addPath(sp); ctx.setFillColor(color(0xFFFFFF, alpha)); ctx.fillPath()
        ctx.restoreGState()
    }
    sparkle(CGPoint(x: r.minX + r.width * 0.8, y: r.minY + r.height * 0.62), s * 0.06, 1)
    sparkle(CGPoint(x: r.minX + r.width * 0.22, y: r.minY + r.height * 0.78), s * 0.032, 0.85)
}

let args = CommandLine.arguments
guard args.count == 3 else { print("uso: make_art.swift icon|png|dmg <saida>"); exit(1) }
let out = URL(fileURLWithPath: args[2])

switch args[1] {
case "icon":
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let px = base * scale
            let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
            try bitmap(px, px) { drawIcon($0, CGFloat(px)) }.write(to: out.appendingPathComponent(name))
        }
    }
case "png":   // prévia/fonte 1024 px
    try bitmap(1024, 1024) { drawIcon($0, 1024) }.write(to: out)
case "dmg":
    // 660×400 pt @2x
    let W = 1320, H = 800
    try bitmap(W, H) { ctx in
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color(0xF4F5FF), color(0xE3F6F8)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: CGFloat(H)), end: CGPoint(x: CGFloat(W), y: 0), options: [])
        // seta entre ícone do app (x=180pt) e Applications (x=480pt), y=200pt (do topo)
        let y = CGFloat(H) - 200 * 2
        ctx.setStrokeColor(color(0x5B5BF7, 0.55)); ctx.setLineWidth(10); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        ctx.setLineDash(phase: 0, lengths: [2, 22])
        ctx.move(to: CGPoint(x: 270 * 2, y: y)); ctx.addLine(to: CGPoint(x: 375 * 2, y: y)); ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.move(to: CGPoint(x: 365 * 2, y: y + 28)); ctx.addLine(to: CGPoint(x: 392 * 2, y: y)); ctx.addLine(to: CGPoint(x: 365 * 2, y: y - 28)); ctx.strokePath()
        // texto
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.current = ns
        let p = NSMutableParagraphStyle(); p.alignment = .center
        ("Arraste o CodeShot para Aplicativos" as NSString).draw(
            in: CGRect(x: 0, y: 90, width: W, height: 60),
            withAttributes: [.font: NSFont.systemFont(ofSize: 34, weight: .semibold), .foregroundColor: NSColor(white: 0.25, alpha: 1), .paragraphStyle: p])
    }.write(to: out)
default:
    print("modo desconhecido"); exit(1)
}
