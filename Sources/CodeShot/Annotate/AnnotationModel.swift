import AppKit

enum ToolKind: String, CaseIterable, Identifiable {
    case select, crop, rectangle, filledRect, ellipse, line, arrow, pencil, highlighter, text, counter, redact, spotlight, background
    var id: String { rawValue }

    var key: String {
        switch self {
        case .select: return "V"
        case .crop: return "K"
        case .pencil: return "D"
        case .spotlight: return "M"
        case .line: return "L"
        case .text: return "T"
        case .arrow: return "A"
        case .counter: return "C"
        case .ellipse: return "E"
        case .redact: return "P"
        case .highlighter: return "H"
        case .rectangle: return "R"
        case .filledRect: return "F"
        case .background: return "B"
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
        case .counter: return "Contador"
        case .redact: return "Ocultar (desfoque/pixelizar)"
        case .spotlight: return "Destaque (Spotlight)"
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

    static func from(key: String) -> ToolKind? { allCases.first { $0.key == key.uppercased() } }
}

enum RedactStyle: Int, CaseIterable, Identifiable {
    case pixelate, blur, secureBlur, blackout
    var id: Int { rawValue }
    var title: String {
        switch self { case .pixelate: return "Pixelizar"; case .blur: return "Desfocar"; case .secureBlur: return "Desfoque seguro"; case .blackout: return "Tarja preta" }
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
    var number = 0
    var redactStyle: RedactStyle = .pixelate
    var inverse = false

    var rect: CGRect { CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y)) }

    var isRectLike: Bool { [.rect, .filledRect, .ellipse, .redact, .spotlight].contains(kind) }
    var isLineLike: Bool { kind == .line || kind == .arrow }
    var isPath: Bool { kind == .pencil || kind == .highlighter }

    var counterRadius: CGFloat { max(12, fontSize * 0.75) }

    func textSize() -> CGSize {
        let s = (text.isEmpty ? " " : text) as NSString
        return s.boundingRect(with: CGSize(width: 4000, height: 4000), options: [.usesLineFragmentOrigin],
                              attributes: [.font: Self.font(fontSize)]).size
    }

    static func font(_ size: CGFloat) -> NSFont { NSFont.systemFont(ofSize: size, weight: .semibold) }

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
            return CGRect(x: p1.x - pad, y: p1.y - pad, width: s.width + pad * 2, height: s.height + pad * 2)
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
    func applyStyleToSelection() {
        guard let id = selectedID else { return }
        update(id) { o in
            o.color = color; o.width = lineWidth; o.shadow = shadow
            if o.kind == .text || o.kind == .counter { o.fontSize = fontSize }
            if o.kind == .text { o.textStyle = textStyle }
            if o.kind == .redact { o.redactStyle = redactStyle }
            if o.kind == .arrow { o.inverse = inverseArrow }
        }
        Prefs.set(color.hexString, PK.annotateLastColorHex)
        Prefs.set(Double(lineWidth), PK.annotateLastWidth)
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
