import AppKit
import CoreText

enum ToolKind: String, CaseIterable, Identifiable {
    case select, crop, rectangle, filledRect, ellipse, line, arrow, pencil, highlighter, text, counter, redact, spotlight, background
    var id: String { rawValue }

    var key: String {
        switch self {
        case .select: return "V"
        case .crop: return "C"
        case .arrow, .line, .rectangle, .filledRect, .ellipse: return "M"
        case .pencil: return "L"
        case .highlighter: return "B"
        case .text: return "T"
        case .counter: return "N"
        case .redact: return "O"
        case .spotlight: return "P"
        case .background: return "G"
        }
    }

    var title: String {
        switch self {
        case .select: return "Selecionar/Mover"
        case .crop: return "Cortar"
        case .rectangle: return "Retângulo"
        case .filledRect: return "Retângulo preenchido"
        case .ellipse: return "Elipse"
        case .line: return "Linha"
        case .arrow: return "Seta"
        case .pencil: return "Lápis"
        case .highlighter: return "Marca-texto"
        case .text: return "Texto"
        case .counter: return "Números"
        case .redact: return "Ocultar (desfoque/pixelizar)"
        case .spotlight: return "Lanterna"
        case .background: return "Fundo"
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .crop: return "crop"
        case .rectangle: return "rectangle"
        case .filledRect: return "rectangle.fill"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .pencil: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .text: return "textformat"
        case .counter: return "1.circle"
        case .redact: return "eye.slash"
        case .spotlight: return "flashlight.on.fill"
        case .background: return "photo.artframe"
        }
    }

    /// Formas que a tecla M alterna, na ordem da barra.
    static let shapes: [ToolKind] = [.arrow, .line, .rectangle, .filledRect, .ellipse]

    static func from(key: String) -> ToolKind? {
        let k = key.uppercased()
        return k == "M" ? nil : allCases.first { $0.key == k }
    }
}

enum RedactStyle: Int, CaseIterable, Identifiable {
    case pixelate, blur, secureBlur, blackout
    var id: Int { rawValue }
    var title: String {
        switch self { case .pixelate: return "Pixelizar"; case .blur: return "Desfocar"; case .secureBlur: return "Desfoque seguro"; case .blackout: return "Tarja preta" }
    }
}

enum TextCase: String, CaseIterable, Codable { case none, upper, lower }

enum TextAlign: String, CaseIterable, Codable {
    case left, center, right, justify
    var ns: NSTextAlignment {
        switch self { case .left: return .left; case .center: return .center; case .right: return .right; case .justify: return .justified }
    }
}

enum FontFamily: String, CaseIterable, Identifiable, Codable {
    case poppins, system, serif, mono
    var id: String { rawValue }
    var title: String {
        switch self { case .poppins: return "Poppins"; case .system: return "Sistema"; case .serif: return "Serifa"; case .mono: return "Mono" }
    }
}

/// Formatação do texto (fonte, negrito, itálico, sublinhado, maiúsculas, alinhamento).
struct TextFormat: Equatable, Codable {
    var bold = true
    var italic = false
    var underline = false
    var textCase: TextCase = .none
    var align: TextAlign = .left
    var family: FontFamily = .poppins
}

extension CGPoint {
    func rotated(around c: CGPoint, by a: CGFloat) -> CGPoint {
        guard a != 0 else { return self }
        let co = cos(a), si = sin(a), dx = x - c.x, dy = y - c.y
        return CGPoint(x: c.x + dx * co - dy * si, y: c.y + dx * si + dy * co)
    }
}

enum TextStyle: Int, CaseIterable, Identifiable {
    case plain, outline, box
    var id: Int { rawValue }
    var title: String { switch self { case .plain: return "Simples"; case .outline: return "Contorno"; case .box: return "Caixa" } }
}

struct Annotation: Identifiable {
    enum Kind { case rect, filledRect, ellipse, line, arrow, pencil, highlighter, text, counter, redact, spotlight }

    var id = UUID()
    var kind: Kind
    var p1: CGPoint
    var p2: CGPoint
    var points: [CGPoint] = []
    var color: NSColor
    var width: CGFloat
    var shadow: Bool
    var text = ""
    var fontSize: CGFloat = 24
    var textStyle: TextStyle = .plain
    /// Largura da caixa de texto (o texto quebra linha nela). 0 = padrão pelo tamanho da fonte.
    var textWidth: CGFloat = 0
    /// Texto simples com cor escolhida pelo fundo (preto no claro, branco no escuro).
    var autoColor = false
    var format = TextFormat()
    /// Rotação em radianos, em volta do centro da caixa.
    var rotation: CGFloat = 0
    /// Oculto pela lista de camadas: não desenha, não exporta e não recebe clique.
    var hidden = false
    var number = 0
    var redactStyle: RedactStyle = .pixelate
    var inverse = false

    var rect: CGRect { CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y)) }

    var isRectLike: Bool { [.rect, .filledRect, .ellipse, .redact, .spotlight].contains(kind) }
    var isLineLike: Bool { kind == .line || kind == .arrow }
    var isPath: Bool { kind == .pencil || kind == .highlighter }

    var counterRadius: CGFloat { max(12, fontSize * 0.75) }

    var wrapWidth: CGFloat { textWidth > 0 ? textWidth : fontSize * 10 }

    static func defaultTextWidth(fontSize: CGFloat, x: CGFloat, maxX: CGFloat) -> CGFloat {
        max(fontSize * 4, min(fontSize * 10, maxX - x - 8))
    }

    /// Texto como aparece na imagem (maiúsculas/minúsculas aplicadas).
    var displayText: String {
        switch format.textCase {
        case .none: return text
        case .upper: return text.uppercased(with: Locale(identifier: "pt_BR"))
        case .lower: return text.lowercased(with: Locale(identifier: "pt_BR"))
        }
    }

    func textAttributes(color: NSColor) -> [NSAttributedString.Key: Any] {
        let ps = NSMutableParagraphStyle()
        ps.alignment = format.align.ns
        ps.lineBreakMode = .byWordWrapping
        var a: [NSAttributedString.Key: Any] = [.font: Self.font(fontSize, format), .foregroundColor: color, .paragraphStyle: ps]
        if format.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return a
    }

    /// Tamanho ocupado pelo texto já quebrado na largura da caixa (largura = linha mais longa).
    func textSize() -> CGSize {
        let s = (text.isEmpty ? " " : displayText) as NSString
        let r = s.boundingRect(with: CGSize(width: wrapWidth, height: 100_000), options: [.usesLineFragmentOrigin],
                               attributes: textAttributes(color: .black))
        return CGSize(width: ceil(r.width), height: ceil(r.height))
    }

    private static let fontsRegistered: Void = {
        for name in ["Poppins-Regular", "Poppins-Bold", "Poppins-Italic", "Poppins-BoldItalic"] {
            if let url = Bundle.main.resourceURL?.appendingPathComponent("Fonts/\(name).ttf"),
               FileManager.default.fileExists(atPath: url.path) {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }()

    static func font(_ size: CGFloat, _ f: TextFormat = TextFormat()) -> NSFont {
        _ = fontsRegistered
        let weight: NSFont.Weight = f.bold ? .bold : .regular
        var font: NSFont
        switch f.family {
        case .poppins:
            let name = "Poppins-" + (f.bold ? (f.italic ? "BoldItalic" : "Bold") : (f.italic ? "Italic" : "Regular"))
            if let p = NSFont(name: name, size: size) { return p }
            font = .systemFont(ofSize: size, weight: weight)
        case .system:
            font = .systemFont(ofSize: size, weight: weight)
        case .serif:
            let base = NSFont.systemFont(ofSize: size, weight: weight)
            font = base.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        case .mono:
            font = .monospacedSystemFont(ofSize: size, weight: weight)
        }
        if f.italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }

    /// Centro da caixa: a rotação gira em volta dele.
    var center: CGPoint { let b = bounds(); return CGPoint(x: b.midX, y: b.midY) }

    /// Caixa de seleção sem rotação (onde ficam as alças).
    var selectionBox: CGRect {
        switch kind {
        case .text: return bounds().insetBy(dx: -4, dy: -4)
        case .rect, .filledRect, .ellipse, .redact, .spotlight: return rect
        default: return bounds()
        }
    }

    /// Clique, considerando rotação e camadas ocultas.
    func contains(_ p: CGPoint) -> Bool {
        guard !hidden else { return false }
        return hitTest(rotation != 0 && !isLineLike ? p.rotated(around: center, by: -rotation) : p)
    }

    var layerName: String {
        switch kind {
        case .text:
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            return t.isEmpty ? "Texto" : t
        case .counter: return "Número \(number)"
        case .rect: return "Retângulo"
        case .filledRect: return "Retângulo preenchido"
        case .ellipse: return "Elipse"
        case .line: return "Linha"
        case .arrow: return "Seta"
        case .pencil: return "Lápis"
        case .highlighter: return "Marca-texto"
        case .redact: return "Ocultar"
        case .spotlight: return "Lanterna"
        }
    }

    var symbol: String {
        switch kind {
        case .rect: return "rectangle"
        case .filledRect: return "rectangle.fill"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .pencil: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .text: return "textformat"
        case .counter: return "1.circle"
        case .redact: return "eye.slash"
        case .spotlight: return "flashlight.on.fill"
        }
    }

    /// Redimensiona a partir do estado do início do arrasto (src) pela alça i, com o lado oposto parado na tela.
    /// 0-3: cantos · 4/5: laterais do texto (só largura).
    static func resized(_ src: Annotation, box b: CGRect, handle i: Int, to p: CGPoint, proportional shift: Bool) -> Annotation {
        var o = src
        let a = src.rotation, c0 = CGPoint(x: b.midX, y: b.midY)
        let lp = p.rotated(around: c0, by: -a)   // ponteiro no referencial do objeto
        var anchor: CGPoint
        var sx: CGFloat = 1, sy: CGFloat = 1
        if i == 4 || i == 5 {
            let minW = src.fontSize * 1.5
            if i == 5 {
                o.textWidth = max(minW, src.wrapWidth + (lp.x - b.maxX))
                anchor = CGPoint(x: b.minX, y: b.minY)
            } else {
                let d = min(lp.x - b.minX, src.wrapWidth - minW)
                o.p1.x += d; o.p2.x += d
                o.textWidth = src.wrapWidth - d
                anchor = CGPoint(x: b.maxX, y: b.minY)
            }
        } else {
            let cs = [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)]
            let corner = cs[i], opp = cs[(i + 2) % 4]
            anchor = opp
            let ux = corner.x - opp.x == 0 ? 1 : corner.x - opp.x
            let uy = corner.y - opp.y == 0 ? 1 : corner.y - opp.y
            sx = (lp.x - opp.x) / ux; sy = (lp.y - opp.y) / uy
            // texto, número e desenho livre mantêm a proporção (nas outras formas, Shift trava)
            if shift || src.kind == .text || src.kind == .counter || src.isPath {
                let k = max(0.05, ((lp.x - opp.x) * ux + (lp.y - opp.y) * uy) / (ux * ux + uy * uy))
                sx = k; sy = k
            }
            if abs(sx) < 0.01 { sx = 0.01 }
            if abs(sy) < 0.01 { sy = 0.01 }
            let f = { (q: CGPoint) -> CGPoint in CGPoint(x: opp.x + (q.x - opp.x) * sx, y: opp.y + (q.y - opp.y) * sy) }
            o.p1 = f(src.p1); o.p2 = f(src.p2); o.points = src.points.map(f)
            if src.kind == .text { o.fontSize = max(6, src.fontSize * sx); o.textWidth = src.wrapWidth * sx }
            if src.kind == .counter { o.fontSize = max(6, src.fontSize * sx) }
        }
        // prende o âncora: compensa a rotação em volta do centro novo e a folga fixa da caixa do texto
        let before = anchor.rotated(around: c0, by: a)
        let nb = o.selectionBox, c1 = CGPoint(x: nb.midX, y: nb.midY)
        let left = (anchor.x == b.minX) == (sx >= 0), top = (anchor.y == b.minY) == (sy >= 0)
        let after = CGPoint(x: left ? nb.minX : nb.maxX, y: top ? nb.minY : nb.maxY).rotated(around: c1, by: a)
        o.offset(before.x - after.x, before.y - after.y)
        return o
    }

    func bounds() -> CGRect {
        switch kind {
        case .pencil, .highlighter:
            guard let f = points.first else { return .zero }
            var r = CGRect(origin: f, size: .zero)
            for p in points { r = r.union(CGRect(origin: p, size: .zero)) }
            let w = kind == .highlighter ? width * 4 : width
            return r.insetBy(dx: -w / 2, dy: -w / 2)
        case .text:
            let s = textSize()
            let pad: CGFloat = textStyle == .box ? 10 : 2
            let w = textStyle == .box && format.align == .left ? s.width : wrapWidth
            return CGRect(x: p1.x - pad, y: p1.y - pad, width: w + pad * 2, height: s.height + pad * 2)
        case .counter:
            let r = counterRadius
            return CGRect(x: p1.x - r, y: p1.y - r, width: r * 2, height: r * 2)
        case .line, .arrow:
            return rect.insetBy(dx: -width * 3, dy: -width * 3)
        default:
            return rect.insetBy(dx: -width / 2, dy: -width / 2)
        }
    }

    func hitTest(_ p: CGPoint) -> Bool {
        let tol = max(6, width)
        switch kind {
        case .line, .arrow: return distance(p, p1, p2) <= tol
        case .pencil, .highlighter:
            return zip(points, points.dropFirst()).contains { distance(p, $0, $1) <= tol + (kind == .highlighter ? width * 2 : 0) }
        case .rect, .ellipse:
            let r = rect
            return r.insetBy(dx: -tol, dy: -tol).contains(p) && !r.insetBy(dx: tol, dy: tol).contains(p)
        default: return bounds().insetBy(dx: -4, dy: -4).contains(p)
        }
    }

    mutating func offset(_ dx: CGFloat, _ dy: CGFloat) {
        p1.x += dx; p1.y += dy; p2.x += dx; p2.y += dy
        points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
    }

    private func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

/// Configuração da Background Tool (fundo estilizado com margem, cantos e sombra).
struct BackgroundSettings: Equatable {
    enum Fill: Equatable { case gradient(Int), solid(NSColor), wallpaper, none }
    var enabled = false
    var fill: Fill = .gradient(0)
    var padding: CGFloat = 64
    var cornerRadius: CGFloat = 12
    var shadow = true

    /// Gradientes próprios do CodeShot.
    static let gradients: [(String, String)] = [
        ("#5B8DEF", "#A970FF"), ("#FF7A59", "#FFC15E"), ("#2BD2A0", "#2F80ED"), ("#F857A6", "#FF5858"),
        ("#11998E", "#38EF7D"), ("#434343", "#000000"), ("#E0EAFC", "#CFDEF3"), ("#FDC830", "#F37335"),
    ]
}

struct DocSnapshot {
    var image: CGImage
    var objects: [Annotation]
}

final class AnnotateDocument: ObservableObject {
    @Published var baseImage: CGImage { didSet { redactCache.removeAll() } }
    let imageScale: CGFloat
    @Published var objects: [Annotation] = []
    @Published var selectedID: UUID?
    @Published var tool: ToolKind = .arrow
    @Published var color: NSColor = NSColor(hex: Prefs.string(PK.annotateLastColorHex)) ?? .systemRed
    @Published var lineWidth: CGFloat = CGFloat(Prefs.double(PK.annotateLastWidth))
    @Published var fontSize: CGFloat = 24
    @Published var textStyle: TextStyle = .plain
    @Published var textFormat: TextFormat = {
        if let d = UserDefaults.standard.data(forKey: "annotateTextFormat"), let f = try? JSONDecoder().decode(TextFormat.self, from: d) { return f }
        return TextFormat()
    }() {
        didSet { if let d = try? JSONEncoder().encode(textFormat) { UserDefaults.standard.set(d, forKey: "annotateTextFormat") } }
    }
    @Published var layersOpen = UserDefaults.standard.object(forKey: "annotateLayersOpen") as? Bool ?? true {
        didSet { UserDefaults.standard.set(layersOpen, forKey: "annotateLayersOpen") }
    }
    @Published var redactStyle: RedactStyle = .pixelate
    @Published var inverseArrow = Prefs.bool(PK.annotateInverseArrow)
    @Published var shadow = Prefs.bool(PK.annotateDrawShadow)
    @Published var background = BackgroundSettings()
    @Published var cropRect: CGRect?
    @Published var zoom: CGFloat = 1
    @Published var dirty = false

    var historyItem: HistoryItem?
    var redactCache: [String: CGImage] = [:]
    private var undoStack: [DocSnapshot] = []
    private var redoStack: [DocSnapshot] = []
    weak var scrollView: NSScrollView?

    init(image: CGImage, scale: CGFloat) {
        baseImage = image
        imageScale = max(1, scale)
    }

    var imageSize: CGSize { CGSize(width: CGFloat(baseImage.width) / imageScale, height: CGFloat(baseImage.height) / imageScale) }
    var imageRect: CGRect { CGRect(origin: .zero, size: imageSize) }

    /// Canvas = imagem, expandido para caber objetos se "expandir automaticamente".
    var canvasRect: CGRect {
        guard Prefs.bool(PK.annotateAutoExpand) else { return imageRect }
        var r = imageRect
        for o in objects where o.kind != .spotlight && o.kind != .redact { r = r.union(o.bounds().insetBy(dx: -8, dy: -8)) }
        return r.integral
    }

    /// Área total renderizada (canvas + margem do fundo).
    var renderRect: CGRect {
        background.enabled ? canvasRect.insetBy(dx: -background.padding, dy: -background.padding) : canvasRect
    }

    var selected: Annotation? { objects.first { $0.id == selectedID } }

    func nextCounter() -> Int { (objects.filter { $0.kind == .counter }.map(\.number).max() ?? 0) + 1 }

    // MARK: Desfazer

    func pushUndo() {
        undoStack.append(DocSnapshot(image: baseImage, objects: objects))
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack.removeAll()
        dirty = true
    }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(DocSnapshot(image: baseImage, objects: objects))
        baseImage = s.image; objects = s.objects; selectedID = nil
    }
    func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(DocSnapshot(image: baseImage, objects: objects))
        baseImage = s.image; objects = s.objects; selectedID = nil
    }

    func update(_ id: UUID, _ change: (inout Annotation) -> Void) {
        guard let i = objects.firstIndex(where: { $0.id == id }) else { return }
        change(&objects[i])
    }

    /// Formatação do texto: muda o padrão dos próximos textos e o texto selecionado.
    func setTextFormat(_ change: (inout TextFormat) -> Void) {
        change(&textFormat)
        guard let id = selectedID, selected?.kind == .text else { return }
        pushUndo()
        update(id) { change(&$0.format) }
        refreshAutoColor(id)
    }

    func toggleHidden(_ id: UUID) {
        pushUndo()
        update(id) { $0.hidden.toggle() }
        if selected?.hidden == true { selectedID = nil }
    }

    func delete(_ id: UUID) {
        pushUndo()
        objects.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil }
    }

    func deleteSelected() {
        guard let id = selectedID else { return }
        pushUndo()
        objects.removeAll { $0.id == id }
        selectedID = nil
    }

    func duplicateSelected() {
        guard var o = selected else { return }
        pushUndo()
        o.id = UUID()
        o.offset(16, 16)
        if o.kind == .counter { o.number = nextCounter() }
        objects.append(o)
        selectedID = o.id
    }

    /// Aplica estilo atual ao objeto selecionado (cor/espessura/etc.).
    func applyStyleToSelection(colorChanged: Bool = false, sizeChanged: Bool = false) {
        guard let id = selectedID else { return }
        update(id) { o in
            if colorChanged { o.autoColor = false }
            if !(o.kind == .text && o.autoColor) { o.color = color }
            o.width = lineWidth; o.shadow = shadow
            // tamanho só quando mudou no seletor: o objeto pode ter sido redimensionado pelos cantos
            if sizeChanged && (o.kind == .text || o.kind == .counter) { o.fontSize = fontSize }
            if o.kind == .text { o.textStyle = textStyle }
            if o.kind == .redact { o.redactStyle = redactStyle }
            if o.kind == .arrow { o.inverse = inverseArrow }
        }
        refreshAutoColor(id)
        Prefs.set(color.hexString, PK.annotateLastColorHex)
        Prefs.set(Double(lineWidth), PK.annotateLastWidth)
    }

    /// Recalcula a cor do texto automático pela luminosidade da imagem embaixo dele.
    func refreshAutoColor(_ id: UUID) {
        guard let o = objects.first(where: { $0.id == id }), o.kind == .text, o.autoColor, o.textStyle == .plain else { return }
        let r = CGRect(x: o.p1.x, y: o.p1.y, width: o.wrapWidth, height: o.textSize().height).intersection(imageRect)
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return }
        let px = CGRect(x: r.minX * imageScale, y: r.minY * imageScale, width: r.width * imageScale, height: r.height * imageScale).integral
        guard let crop = baseImage.cropping(to: px) else { return }
        // reduz para 16x16 e tira a média
        let n = 16
        var buf = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = buf.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return }
        var sum = 0.0
        for i in stride(from: 0, to: buf.count, by: 4) { sum += 0.299 * Double(buf[i]) + 0.587 * Double(buf[i + 1]) + 0.114 * Double(buf[i + 2]) }
        let light = sum / Double(n * n) > 140
        update(id) { $0.color = light ? .black : .white }
    }

    func applyCrop() {
        guard let c = cropRect?.intersection(imageRect), c.width > 4, c.height > 4 else { cropRect = nil; return }
        let px = CGRect(x: c.minX * imageScale, y: c.minY * imageScale, width: c.width * imageScale, height: c.height * imageScale)
        guard let img = ImageOps.crop(baseImage, px) else { return }
        pushUndo()
        baseImage = img
        for i in objects.indices { objects[i].offset(-c.minX, -c.minY) }
        cropRect = nil
        tool = .select
    }
}
