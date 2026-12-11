import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AnnotateWindowController: NSObject, NSWindowDelegate {
    private static var openControllers: [AnnotateWindowController] = []

    let doc: AnnotateDocument
    let window: NSWindow
    fileprivate weak var canvas: CanvasView?
    private var tempURL: URL?

    static func open(url: URL) {
        guard let l = ImageOps.load(url) else { Toast.show("Não foi possível abrir a imagem", symbol: "exclamationmark.triangle.fill"); return }
        open(image: l.image, scale: l.scale)
    }

    static func open(image: CGImage, scale: CGFloat, historyItem: HistoryItem? = nil) {
        let c = AnnotateWindowController(image: image, scale: scale, historyItem: historyItem)
        openControllers.append(c)
        c.window.makeKeyAndOrderFront(nil)      // primeiro mostra…
        AppPolicy.documentOpened()              // …depois ativa/ajusta o Dock
        c.fitIfNeeded()
    }

    /// Monta um editor fora da tela e descarta: aquece SwiftUI, toolbar e fontes.
    static func prewarm() {
        guard let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let img = ctx.makeImage() else { return }
        let c = AnnotateWindowController(image: img, scale: 1, historyItem: nil)
        c.window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        c.window.contentView?.layoutSubtreeIfNeeded()
        c.window.displayIfNeeded()
        c.window.delegate = nil
        c.window.orderOut(nil)
    }

    private init(image: CGImage, scale: CGFloat, historyItem: HistoryItem?) {
        doc = AnnotateDocument(image: image, scale: scale)
        doc.historyItem = historyItem
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        super.init()
        let root = AnnotateRootView(doc: doc, controller: self)
        window.contentViewController = NSHostingController(rootView: root)
        window.title = historyItem?.fileName ?? "CodeShot — Anotar"
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none          // abre instantâneo, sem animação de zoom
        window.delegate = self
        window.level = Prefs.bool(PK.annotateAlwaysOnTop) ? .floating : .normal
        window.minSize = NSSize(width: 860, height: 520)
        let tb = NSToolbar(identifier: "codeshot.annotate")
        tb.delegate = self
        tb.displayMode = .iconOnly
        tb.allowsUserCustomization = false
        tb.centeredItemIdentifiers = [.csTools]
        window.toolbar = tb
        window.toolbarStyle = .unified
        let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let w = min(max(doc.imageSize.width + 2 * CanvasView.pad + 40, 980), vf.width * 0.9)
        let h = min(max(doc.imageSize.height + 2 * CanvasView.pad + 150, 620), vf.height * 0.9)
        window.setContentSize(NSSize(width: w, height: h))
        window.center()
    }

    func attach(canvas: CanvasView, scroll: NSScrollView) {
        self.canvas = canvas
        doc.scrollView = scroll
        canvas.onCommand = { [weak self] cmd in MainActor.assumeIsolated { self?.command(cmd) } }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.window.makeFirstResponder(canvas)
                self?.fitIfNeeded()
            }
        }
    }

    private func fitIfNeeded() {
        guard let sv = doc.scrollView, let c = canvas else { return }
        let vis = sv.contentSize
        if c.frame.width > vis.width || c.frame.height > vis.height { sv.magnify(toFit: c.frame); doc.zoom = sv.magnification }
    }

    func command(_ cmd: String) {
        switch cmd {
        case "copy": copyImage()
        case "save": save()
        case "copyClose": copyAndClose()
        case "saveClose": saveAndClose()
        case "saveAs": saveAs()
        case "zoomIn": setZoom(doc.zoom * 1.25)
        case "zoomOut": setZoom(doc.zoom / 1.25)
        case "zoomActual": setZoom(1)
        case "zoomFit": if let sv = doc.scrollView, let c = canvas { sv.magnify(toFit: c.frame); doc.zoom = sv.magnification }
        default: break
        }
    }

    func syncCanvas() { canvas?.sync() }

    func setZoom(_ z: CGFloat) {
        let v = min(max(z, 0.1), 8)
        doc.scrollView?.magnification = v
        doc.zoom = v
    }

    // MARK: Saída

    func rendered() -> CGImage? {
        canvas?.commitTextEditing()
        return AnnotationRenderer.render(doc)
    }

    func copyImage() {
        guard let img = rendered() else { return }
        ImageOps.copyToPasteboard(image: img, file: nil, scale: doc.imageScale)
        Sound.play(.done)
        Toast.show("Imagem copiada")
    }

    /// Copia a imagem com as anotações, atualiza o histórico e fecha.
    func copyAndClose() {
        guard let img = rendered() else { return }
        ImageOps.copyToPasteboard(image: img, file: nil, scale: doc.imageScale)
        if doc.dirty, let item = doc.historyItem { HistoryStore.shared.replaceImage(of: item, with: img, scale: doc.imageScale) }
        doc.dirty = false
        Sound.play(.done)
        Toast.show("Imagem copiada")
        if Prefs.bool(PK.annotateCloseAfterExport) { window.close() }
    }

    /// Salva na pasta de exportação (com as anotações) e fecha.
    func saveAndClose() {
        save()
        if !doc.dirty && Prefs.bool(PK.annotateCloseAfterExport) { window.close() }
    }

    private var format: String { Prefs.string(PK.screenshotFormat) }

    func save() {
        guard let img = rendered() else { return }
        if let item = doc.historyItem { HistoryStore.shared.replaceImage(of: item, with: img, scale: doc.imageScale) }
        let base = doc.historyItem.map { ($0.fileName as NSString).deletingPathExtension } ?? FileNaming.make()
        try? FileManager.default.createDirectory(at: Prefs.exportURL, withIntermediateDirectories: true)
        let url = FileNaming.uniqueURL(in: Prefs.exportURL, base: base, ext: ImageOps.ext(for: format))
        do {
            try ImageOps.write(img, to: url, format: format, pointScale: doc.imageScale)
            doc.dirty = false
            Sound.play(.done)
            Toast.show("Salvo em \(url.deletingLastPathComponent().lastPathComponent)", symbol: "square.and.arrow.down") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        } catch { Toast.show("Falha ao salvar", symbol: "exclamationmark.triangle.fill") }
    }

    func saveAs() {
        guard let img = rendered() else { return }
        let name = "\(FileNaming.make(consumeCounter: false)).\(ImageOps.ext(for: format))"
        guard let url = FilePrompts.save(suggestedName: name, types: [.png, .jpeg, .heic, .tiff]) else { return }
        let ext = url.pathExtension.lowercased()
        let fmt = ext == "jpg" || ext == "jpeg" ? "jpeg" : (["heic", "tiff", "png"].contains(ext) ? ext : "png")
        try? ImageOps.write(img, to: url, format: fmt, pointScale: doc.imageScale)
        doc.dirty = false
    }

    func pin() {
        guard let img = rendered() else { return }
        PinWindowController.show(image: img, scale: doc.imageScale)
    }

    /// Arquivo temporário renderizado para arrastar/compartilhar.
    func exportTempFile() -> URL? {
        guard let img = rendered() else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("CodeShotDrag", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = doc.historyItem.map { ($0.fileName as NSString).deletingPathExtension } ?? FileNaming.make(consumeCounter: false)
        let url = dir.appendingPathComponent(base).appendingPathExtension("png")
        try? FileManager.default.removeItem(at: url)
        try? ImageOps.write(img, to: url, format: "png", pointScale: doc.imageScale)
        tempURL = url
        return url
    }

    func dragPreview() -> NSImage? {
        guard let img = AnnotationRenderer.render(doc) else { return nil }
        return ImageOps.nsImage(img, scale: doc.imageScale)
    }

    // MARK: Janela

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        canvas?.commitTextEditing()
        guard doc.dirty else { return true }
        let a = NSAlert()
        a.messageText = "Salvar alterações antes de fechar?"
        a.addButton(withTitle: "Salvar")
        a.addButton(withTitle: "Descartar")
        a.addButton(withTitle: "Cancelar")
        switch a.runModal() {
        case .alertFirstButtonReturn: save(); return true
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    func windowWillClose(_ notification: Notification) {
        Self.openControllers.removeAll { $0 === self }
        AppPolicy.documentClosed()
    }
}

// MARK: - Toolbar nativa

extension NSToolbarItem.Identifier {
    static let csTools = NSToolbarItem.Identifier("codeshot.tools")
    static let csHistory = NSToolbarItem.Identifier("codeshot.history")
}

extension AnnotateWindowController: NSToolbarDelegate {
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, .csTools, .flexibleSpace, .csHistory]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        let host: NSView
        switch id {
        case .csTools:
            host = NSHostingView(rootView: ToolPalette(doc: doc, select: { [weak self] t in self?.canvas?.selectTool(t) }))
            item.label = "Ferramentas"
        case .csHistory:
            host = NSHostingView(rootView: HistoryButtons(doc: doc, sync: { [weak self] in self?.canvas?.sync() }))
            item.label = "Histórico"
        default:
            return nil
        }
        (host as? NSHostingView<ToolPalette>)?.sizingOptions = [.intrinsicContentSize]
        (host as? NSHostingView<HistoryButtons>)?.sizingOptions = [.intrinsicContentSize]
        item.view = host
        item.isBordered = false
        return item
    }
}

// MARK: - Peças visuais

private enum Palette {
    static let colors: [NSColor] = [
        NSColor(hex: "#FF3B30")!, NSColor(hex: "#FF9500")!, NSColor(hex: "#FFCC00")!, NSColor(hex: "#34C759")!,
        NSColor(hex: "#30B0C7")!, NSColor(hex: "#007AFF")!, NSColor(hex: "#5856D6")!, NSColor(hex: "#AF52DE")!,
        NSColor(hex: "#FF2D55")!, NSColor(hex: "#1C1C1E")!, NSColor(hex: "#8E8E93")!, NSColor(hex: "#FFFFFF")!,
    ]
    static let widths: [CGFloat] = [2, 4, 6, 10, 16]
    static let groups: [[ToolKind]] = [
        [.select, .crop],
        [.arrow, .line, .rectangle, .filledRect, .ellipse],
        [.pencil, .highlighter, .text, .counter],
        [.redact, .spotlight],
        [.background],
    ]
}

/// Botão quadrado com hover e estado ativo.
private struct IconButton: View {
    let symbol: String
    var active = false
    var size: CGFloat = 32
    var help = ""
    let action: () -> Void
    @Local private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(active ? Color.white : Color.primary.opacity(0.85))
                .frame(width: size, height: size - 2)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(active ? Color.accentColor : Color.primary.opacity(hover ? 0.08 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .animation(.easeOut(duration: 0.12), value: active)
    }
}

private struct ToolPalette: View {
    @ObservedObject var doc: AnnotateDocument
    let select: (ToolKind) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Palette.groups.indices, id: \.self) { gi in
                if gi > 0 { Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 18) }
                HStack(spacing: 1) {
                    ForEach(Palette.groups[gi]) { t in
                        IconButton(symbol: t.symbol,
                                   active: t == .background ? (doc.tool == .background || doc.background.enabled) : doc.tool == t,
                                   help: "\(t.title)  \(t.key)") { select(t) }
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
    }
}

private struct HistoryButtons: View {
    @ObservedObject var doc: AnnotateDocument
    let sync: () -> Void

    var body: some View {
        HStack(spacing: 1) {
            IconButton(symbol: "arrow.uturn.backward", help: "Desfazer  ⌘Z") { doc.undo(); sync() }
                .disabled(!doc.canUndo).opacity(doc.canUndo ? 1 : 0.35)
            IconButton(symbol: "arrow.uturn.forward", help: "Refazer  ⇧⌘Z") { doc.redo(); sync() }
                .disabled(!doc.canRedo).opacity(doc.canRedo ? 1 : 0.35)
        }
        .padding(.trailing, 4)
    }
}

// MARK: - Raiz

private struct AnnotateRootView: View {
    @ObservedObject var doc: AnnotateDocument
    let controller: AnnotateWindowController

    var body: some View {
        VStack(spacing: 0) {
            PropertyBar(doc: doc, controller: controller)
            Divider()
            CanvasRepresentable(doc: doc, controller: controller)
            Divider()
            AnnotateBottomBar(doc: doc, controller: controller)
        }
        .frame(minWidth: 860, minHeight: 460)
    }
}

private struct CanvasRepresentable: NSViewRepresentable {
    @ObservedObject var doc: AnnotateDocument
    let controller: AnnotateWindowController

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSScrollView()
        sv.contentView = CenteringClipView()
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = true
        sv.autohidesScrollers = true
        sv.scrollerStyle = .overlay
        sv.allowsMagnification = true
        sv.minMagnification = 0.1
        sv.maxMagnification = 8
        sv.drawsBackground = true
        sv.backgroundColor = NSColor(name: nil) { ap in
            ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.89, alpha: 1)
        }
        let canvas = CanvasView(doc: doc)
        sv.documentView = canvas
        controller.attach(canvas: canvas, scroll: sv)
        NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveMagnifyNotification, object: sv, queue: .main) { _ in
            MainActor.assumeIsolated { doc.zoom = sv.magnification }
        }
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        (sv.documentView as? CanvasView)?.sync()
    }
}

// MARK: - Barra de propriedades (contextual)

private struct PropertyBar: View {
    @ObservedObject var doc: AnnotateDocument
    let controller: AnnotateWindowController

    private var styleTarget: Bool {
        doc.tool != .select && doc.tool != .crop && doc.tool != .background || doc.selectedID != nil
    }

    var body: some View {
        HStack(spacing: 14) {
            Label(doc.tool.title, systemImage: doc.tool.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(minWidth: 120, alignment: .leading)

            switch doc.tool {
            case .background:
                BackgroundControls(doc: doc)
            case .crop:
                Text(doc.cropRect == nil ? "Arraste sobre a imagem para definir o corte"
                                         : "\(Int((doc.cropRect?.width ?? 0) * doc.imageScale)) × \(Int((doc.cropRect?.height ?? 0) * doc.imageScale)) px")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                if doc.cropRect != nil {
                    Button("Cancelar") { doc.cropRect = nil; controller.syncCanvas() }.controlSize(.small)
                    Button("Aplicar corte") { doc.applyCrop(); controller.syncCanvas() }
                        .controlSize(.small).buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: [])
                }
            default:
                if styleTarget {
                    if usesColor { ColorWell(doc: doc) }
                    if needsWidth { WidthPicker(doc: doc) }
                    toolOptions
                    if usesShadow { ShadowToggle(doc: doc) }
                    if effectiveKind == .spotlight {
                        Text("Arraste para destacar uma área; o resto escurece")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Clique num objeto para editar · Arraste para mover")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)

            if doc.selectedID != nil {
                IconButton(symbol: "plus.square.on.square", size: 28, help: "Duplicar  ⌘D") { doc.duplicateSelected(); controller.syncCanvas() }
                IconButton(symbol: "trash", size: 28, help: "Apagar  ⌫") { doc.deleteSelected(); controller.syncCanvas() }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(.bar)
    }

    private var effectiveKind: ToolKind {
        if doc.tool == .select, let s = doc.selected {
            switch s.kind {
            case .text: return .text
            case .counter: return .counter
            case .redact: return .redact
            case .arrow: return .arrow
            case .filledRect: return .filledRect
            case .spotlight: return .spotlight
            default: return .rectangle
            }
        }
        return doc.tool
    }

    private var usesColor: Bool { ![.redact, .spotlight].contains(effectiveKind) }
    private var usesShadow: Bool { ![.redact, .spotlight, .highlighter].contains(effectiveKind) }

    private var needsWidth: Bool {
        ![.text, .counter, .redact, .spotlight, .filledRect].contains(effectiveKind)
    }

    @ViewBuilder private var toolOptions: some View {
        switch effectiveKind {
        case .text:
            FontSizeControl(doc: doc)
            Picker("", selection: Binding(get: { doc.textStyle }, set: { doc.textStyle = $0; doc.applyStyleToSelection(); controller.syncCanvas() })) {
                ForEach(TextStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 210).controlSize(.small)
        case .counter:
            FontSizeControl(doc: doc)
        case .redact:
            Picker("", selection: Binding(get: { doc.redactStyle }, set: { doc.redactStyle = $0; doc.applyStyleToSelection(); controller.syncCanvas() })) {
                ForEach(RedactStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 340).controlSize(.small)
        case .arrow:
            PillToggle(title: "Inverter", symbol: "arrow.left.arrow.right", isOn: doc.inverseArrow) {
                doc.inverseArrow.toggle(); doc.applyStyleToSelection(); controller.syncCanvas()
            }
        default:
            EmptyView()
        }
    }
}

private struct PillToggle: View {
    let title: String
    let symbol: String
    let isOn: Bool
    let action: () -> Void
    @Local private var hover = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10).frame(height: 24)
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .background(Capsule().fill(isOn ? Color.accentColor : Color.primary.opacity(hover ? 0.12 : 0.07)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct ShadowToggle: View {
    @ObservedObject var doc: AnnotateDocument
    var body: some View {
        PillToggle(title: "Sombra", symbol: "shadow", isOn: doc.shadow) {
            doc.shadow.toggle(); doc.applyStyleToSelection(); Prefs.set(doc.shadow, PK.annotateDrawShadow)
            doc.objectWillChange.send()
        }
    }
}

private struct ColorWell: View {
    @ObservedObject var doc: AnnotateDocument
    @Local private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                Circle().fill(Color(nsColor: doc.color))
                    .frame(width: 18, height: 18)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8).frame(height: 24)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Cor")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                    ForEach(Palette.colors, id: \.self) { c in
                        let sel = doc.color.hexString == c.hexString
                        Circle().fill(Color(nsColor: c))
                            .frame(width: 24, height: 24)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
                            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: sel ? 2.5 : 0).padding(-4))
                            .onTapGesture { doc.color = c; doc.applyStyleToSelection(); open = false }
                    }
                }
                Divider()
                ColorPicker("Personalizada", selection: Binding(get: { Color(nsColor: doc.color) },
                                                                 set: { doc.color = NSColor($0); doc.applyStyleToSelection() }))
                    .font(.system(size: 12))
            }
            .padding(14)
        }
    }
}

private struct WidthPicker: View {
    @ObservedObject var doc: AnnotateDocument
    @Local private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                Capsule().fill(Color.primary.opacity(0.8)).frame(width: 22, height: max(1.5, min(doc.lineWidth, 10)))
                Text("\(Int(doc.lineWidth))").font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8).frame(height: 24)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Espessura")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(spacing: 4) {
                ForEach(Palette.widths, id: \.self) { w in
                    Button {
                        doc.lineWidth = w; doc.applyStyleToSelection(); open = false
                    } label: {
                        HStack {
                            Capsule().fill(Color.primary).frame(width: 70, height: w)
                            Spacer()
                            Text("\(Int(w)) pt").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10).frame(width: 140, height: 30)
                        .background(RoundedRectangle(cornerRadius: 6).fill(doc.lineWidth == w ? Color.accentColor.opacity(0.18) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
    }
}

private struct FontSizeControl: View {
    @ObservedObject var doc: AnnotateDocument
    var body: some View {
        HStack(spacing: 0) {
            step("minus") { doc.fontSize = max(10, doc.fontSize - 2) }
            Text("\(Int(doc.fontSize))")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .frame(width: 30)
            step("plus") { doc.fontSize = min(120, doc.fontSize + 2) }
        }
        .frame(height: 24)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
        .help("Tamanho da fonte")
    }

    private func step(_ s: String, _ a: @escaping () -> Void) -> some View {
        Button { a(); doc.applyStyleToSelection() } label: {
            Image(systemName: s).font(.system(size: 10, weight: .bold)).frame(width: 24, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct BackgroundControls: View {
    @ObservedObject var doc: AnnotateDocument

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: $doc.background.enabled).toggleStyle(.switch).labelsHidden().controlSize(.small)
            HStack(spacing: 5) {
                ForEach(BackgroundSettings.gradients.indices, id: \.self) { i in
                    let g = BackgroundSettings.gradients[i]
                    swatch(selected: doc.background.fill == .gradient(i)) {
                        LinearGradient(colors: [Color(nsColor: NSColor(hex: g.0)!), Color(nsColor: NSColor(hex: g.1)!)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    } action: { doc.background.fill = .gradient(i); doc.background.enabled = true }
                }
                swatch(selected: doc.background.fill == .wallpaper) {
                    Image(systemName: "photo").font(.system(size: 10)).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.primary.opacity(0.08))
                } action: { doc.background.fill = .wallpaper; doc.background.enabled = true }
                ColorPicker("", selection: Binding(get: {
                    if case .solid(let c) = doc.background.fill { return Color(nsColor: c) }
                    return .white
                }, set: { doc.background.fill = .solid(NSColor($0)); doc.background.enabled = true }))
                .labelsHidden().frame(width: 26).help("Cor sólida")
            }
            .disabled(!doc.background.enabled)
            .opacity(doc.background.enabled ? 1 : 0.4)

            labeledSlider("Margem", value: $doc.background.padding, range: 0...200, width: 90)
            labeledSlider("Cantos", value: $doc.background.cornerRadius, range: 0...40, width: 70)
            PillToggle(title: "Sombra", symbol: "shadow", isOn: doc.background.shadow) { doc.background.shadow.toggle() }
                .disabled(!doc.background.enabled)
        }
    }

    private func swatch<C: View>(selected: Bool, @ViewBuilder content: () -> C, action: @escaping () -> Void) -> some View {
        content()
            .frame(width: 22, height: 22)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.accentColor, lineWidth: selected ? 2 : 0).padding(-3))
            .onTapGesture(perform: action)
    }

    private func labeledSlider(_ t: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>, width: CGFloat) -> some View {
        HStack(spacing: 6) {
            Text(t).font(.system(size: 11)).foregroundStyle(.secondary)
            Slider(value: value, in: range).controlSize(.mini).frame(width: width)
        }
        .disabled(!doc.background.enabled)
    }
}

// MARK: - Barra inferior

private struct AnnotateBottomBar: View {
    @ObservedObject var doc: AnnotateDocument
    let controller: AnnotateWindowController

    var body: some View {
        ZStack {
            HStack(spacing: 10) {
                zoomControl
                Text("\(Int(doc.imageSize.width * doc.imageScale)) × \(Int(doc.imageSize.height * doc.imageScale))")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.tertiary)
                Spacer()
                IconButton(symbol: "pin", size: 28, help: "Fixar na tela") { controller.pin() }
                ShareButton(controller: controller).frame(width: 28, height: 26).help("Compartilhar")
                Menu {
                    Button("Salvar como…") { controller.saveAs() }
                    Button("Copiar") { controller.copyImage() }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28)
                Button("Copiar") { controller.copyAndClose() }
                    .help("Copiar  ⌘C")
                Button("Salvar") { controller.saveAndClose() }
                    .help("Salvar  ⌘S")
                    .buttonStyle(.borderedProminent)
            }
            DragMePill(controller: controller)
        }
        .controlSize(.regular)
        .padding(.horizontal, 12)
        .frame(height: 48)
        .background(.bar)
    }

    private var zoomControl: some View {
        HStack(spacing: 0) {
            zbtn("minus", "Diminuir  ⌘−") { controller.command("zoomOut") }
            Menu {
                Button("Ajustar à janela") { controller.command("zoomFit") }
                Divider()
                ForEach([50, 100, 200], id: \.self) { p in
                    Button("\(p)%") { controller.setZoom(CGFloat(p) / 100) }
                }
            } label: {
                Text("\(Int((doc.zoom * 100).rounded()))%").font(.system(size: 11, weight: .medium).monospacedDigit())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 46)
            zbtn("plus", "Aumentar  ⌘+") { controller.command("zoomIn") }
        }
        .frame(height: 26)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
    }

    private func zbtn(_ s: String, _ help: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Image(systemName: s).font(.system(size: 10, weight: .bold)).frame(width: 26, height: 26).contentShape(Rectangle())
        }.buttonStyle(.plain).help(help)
    }
}

private struct DragMePill: View {
    let controller: AnnotateWindowController
    @Local private var hover = false

    var body: some View {
        ZStack {
            Capsule().fill(Color.accentColor.opacity(hover ? 0.22 : 0.13))
            Capsule().strokeBorder(Color.accentColor.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            HStack(spacing: 6) {
                Image(systemName: "hand.point.up.left.and.text")
                Text("Arraste-me")
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.accentColor)
            .allowsHitTesting(false)
            FileDragSource(file: { controller.exportTempFile() }, image: { controller.dragPreview() })
        }
        .frame(width: 140, height: 30)
        .onHover { hover = $0 }
        .help("Arraste a imagem final para qualquer app")
    }
}

private struct ShareButton: NSViewRepresentable {
    let controller: AnnotateWindowController
    func makeNSView(context: Context) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "Compartilhar")!,
                         target: context.coordinator, action: #selector(Coordinator.click(_:)))
        b.bezelStyle = .accessoryBarAction
        b.isBordered = false
        b.symbolConfiguration = .init(pointSize: 14, weight: .medium)
        return b
    }
    func updateNSView(_ nsView: NSButton, context: Context) { context.coordinator.controller = controller }
    func makeCoordinator() -> Coordinator { Coordinator(controller: controller) }

    final class Coordinator: NSObject {
        var controller: AnnotateWindowController
        init(controller: AnnotateWindowController) { self.controller = controller }
        @objc func click(_ sender: NSButton) {
            MainActor.assumeIsolated {
                guard let url = controller.exportTempFile() else { return }
                NSSharingServicePicker(items: [url]).show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
            }
        }
    }
}
