import AppKit
import AVFoundation
import SwiftUI

/// Gerencia a pilha de miniaturas flutuantes pós-captura.
@MainActor
final class QuickAccessManager {
    static let shared = QuickAccessManager()
    private var cards: [QuickAccessCard] = []
    private var recentlyClosed: [HistoryItem] = []
    private var screen: NSScreen?

    var openItemIDs: Set<String> { Set(cards.map(\.item.id)) }

    func show(_ item: HistoryItem) {
        if cards.isEmpty || Prefs.bool(PK.qaFollowCursor) {
            screen = Prefs.bool(PK.qaFollowCursor) ? Geo.screenUnderMouse() : (NSScreen.main ?? NSScreen.screens[0])
        }
        let card = QuickAccessCard(item: item, manager: self)
        cards.append(card)
        layout(animatedNew: card)
    }

    func close(_ card: QuickAccessCard, remember: Bool = true) {
        card.invalidate()
        card.panel.orderOut(nil)                  // sai na hora, sem fade
        cards.removeAll { $0 === card }
        if remember {
            recentlyClosed.insert(card.item, at: 0)
            recentlyClosed = Array(recentlyClosed.prefix(20))
        }
        layout(animatedNew: nil)
    }

    func closeAll() { cards.forEach { close($0) } }

    func restoreRecentlyClosed() {
        while let item = recentlyClosed.first {
            recentlyClosed.removeFirst()
            if FileManager.default.fileExists(atPath: HistoryStore.shared.url(for: item).path) { show(item); return }
        }
        Toast.show("Nada para restaurar", symbol: "tray")
    }

    private func layout(animatedNew: QuickAccessCard?) {
        guard let screen = screen ?? NSScreen.main else { return }
        let vf = screen.visibleFrame
        let right = Prefs.int(PK.qaPosition) == 1
        var y = vf.minY + 16
        for c in cards.reversed() {
            let s = c.size
            let x = right ? vf.maxX - s.width - 16 : vf.minX + 16
            let target = CGRect(x: x, y: y, width: s.width, height: s.height)
            // Sem deslizar/fade: aparece e se reorganiza na hora.
            c.panel.setFrame(target, display: true)
            if c === animatedNew {
                c.panel.alphaValue = 1
                c.panel.orderFrontRegardless()
            }
            y += s.height + 12
            if y > vf.maxY - 100 { break }
        }
    }
}

final class QuickAccessModel: ObservableObject {
    @Published var thumbnail: NSImage?
    @Published var hovering = false
    @Published var remaining: Int?
}

@MainActor
final class QuickAccessCard {
    let item: HistoryItem
    let panel: NSPanel
    let model = QuickAccessModel()
    let size: CGSize
    private weak var manager: QuickAccessManager?
    private var timer: Timer?
    private var remaining: Int = 0

    init(item: HistoryItem, manager: QuickAccessManager) {
        self.item = item
        self.manager = manager
        let k = CGFloat(Prefs.double(PK.qaSize))
        let url = HistoryStore.shared.url(for: item)
        var aspect: CGFloat = 16 / 10
        if item.isImage || item.kind == .gif, let t = ImageOps.thumbnail(url, maxPixel: 640) {
            model.thumbnail = NSImage(cgImage: t, size: .zero)
            aspect = CGFloat(t.width) / CGFloat(max(1, t.height))
        }
        let w = 220 * k
        size = CGSize(width: w, height: min(max(w / aspect, 110 * k), 240 * k))
        panel = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: QuickAccessCardView(card: self, model: model))
        if item.kind == .video { loadVideoThumbnail(url) }
        startTimer()
    }

    private func loadVideoThumbnail(_ url: URL) {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 640)
        Task { @MainActor in
            if let (img, _) = try? await gen.image(at: .zero) { model.thumbnail = NSImage(cgImage: img, size: .zero) }
        }
    }

    // MARK: Timer de fechamento automático

    private func startTimer() {
        guard Prefs.bool(PK.qaAutoClose) else { return }
        remaining = Prefs.int(PK.qaAutoCloseInterval)
        model.remaining = remaining
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        guard !model.hovering else { return }  // pausa sob o mouse
        remaining -= 1
        model.remaining = remaining
        if remaining <= 0 {
            if Prefs.int(PK.qaAutoCloseAction) == 1 { CaptureDelivery.saveToExport(item) }
            manager?.close(self)
        }
    }

    func hover(_ on: Bool) {
        model.hovering = on
        if !on && Prefs.bool(PK.qaAutoClose) { remaining = max(remaining, 3); model.remaining = remaining }
    }

    func invalidate() { timer?.invalidate(); timer = nil }

    // MARK: Ações

    var fileURL: URL { HistoryStore.shared.url(for: item) }

    func copy() {
        let img = item.isImage ? ImageOps.load(fileURL)?.image : nil
        ImageOps.copyToPasteboard(image: img, file: fileURL, scale: item.scale)
        Toast.show("Copiado")
        manager?.close(self)
    }

    func save() {
        if CaptureDelivery.saveToExport(item, ask: Prefs.bool(PK.qaSaveAsk)) != nil {
            Toast.show("Salvo em \(Prefs.exportURL.lastPathComponent)", symbol: "square.and.arrow.down")
            manager?.close(self)
        }
    }

    func annotate() {
        guard item.isImage, let l = ImageOps.load(fileURL) else { return }
        AnnotateWindowController.open(image: l.image, scale: item.scale, historyItem: item)
        manager?.close(self)
    }

    func pin() {
        guard item.isImage, let l = ImageOps.load(fileURL) else { return }
        PinWindowController.show(image: l.image, scale: item.scale)
        manager?.close(self)
    }

    func editVideo() {
        VideoEditorWindowController.open(url: fileURL, historyItem: item)
        manager?.close(self)
    }

    func open() {
        if item.isImage { annotate() } else if item.kind == .video { editVideo() } else { NSWorkspace.shared.open(fileURL) }
    }

    func revealInFinder() { NSWorkspace.shared.activateFileViewerSelecting([fileURL]) }
    func close() { manager?.close(self) }
    func dragEnded(_ ok: Bool) { if ok && Prefs.bool(PK.qaCloseAfterDrag) { manager?.close(self) } }
}

private struct QuickAccessCardView: View {
    let card: QuickAccessCard
    @ObservedObject var model: QuickAccessModel

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor))
            if let t = model.thumbnail {
                Image(nsImage: t).resizable().aspectRatio(contentMode: .fit).padding(4)
            } else {
                Image(systemName: card.item.kind == .video ? "film" : "photo").font(.largeTitle).foregroundStyle(.secondary)
            }
            // superfície de arrasto + duplo clique
            FileDragSource(file: { card.fileURL }, image: { model.thumbnail },
                           onEnded: { card.dragEnded($0) }, onDoubleClick: { card.open() })

            if model.hovering { hoverOverlay }

            if card.item.kind != .image {
                VStack { Spacer(); HStack {
                    Label(card.item.kind == .gif ? "GIF" : "Vídeo", systemImage: card.item.kind == .gif ? "photo.stack" : "film")
                        .font(.caption2.bold()).padding(4).background(.black.opacity(0.6), in: Capsule()).foregroundStyle(.white)
                    Spacer()
                } }.padding(8).allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.15)))
        .onHover { card.hover($0) }
    }

    private var hoverOverlay: some View {
        ZStack {
            Color.black.opacity(0.45).allowsHitTesting(false)
            VStack(spacing: 8) {
                pill("Copiar", "doc.on.doc") { card.copy() }
                pill("Salvar", "square.and.arrow.down") { card.save() }
            }
            VStack {
                HStack {
                    corner("xmark", "Fechar") { card.close() }
                    Spacer()
                    if let r = model.remaining { Text("\(r)s").font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.7)) }
                    Spacer()
                    if card.item.isImage { corner("pin", "Fixar na tela") { card.pin() } }
                }
                Spacer()
                HStack {
                    if card.item.isImage { corner("pencil", "Anotar") { card.annotate() } }
                    if card.item.kind == .video { corner("scissors", "Editar vídeo") { card.editVideo() } }
                    Spacer()
                    corner("folder", "Mostrar no Finder") { card.revealInFinder() }
                }
            }.padding(8)
        }
    }

    private func pill(_ t: String, _ s: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Label(t, systemImage: s).font(.system(size: 12, weight: .semibold)).frame(width: 96).padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .background(.white.opacity(0.92), in: Capsule())
        .foregroundStyle(.black)
    }

    private func corner(_ s: String, _ help: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Image(systemName: s).font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24)
                .background(.white.opacity(0.92), in: Circle()).foregroundStyle(.black)
        }.buttonStyle(.plain).help(help)
    }
}
