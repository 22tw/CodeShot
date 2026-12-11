import AppKit
import SwiftUI
import Vision

final class ScrollingState: ObservableObject {
    @Published var running = false
    @Published var frames = 0
    @Published var height = 0
    @Published var preview: NSImage?
    @Published var autoScroll = false
}

/// Captura com rolagem: captura a área repetidamente, mede o deslocamento vertical entre quadros
/// (Vision `VNTranslationalImageRegistrationRequest`, verificado por comparação de linhas) e emenda as faixas novas.
@MainActor
final class ScrollingCaptureCoordinator {
    static let shared = ScrollingCaptureCoordinator()

    private let state = ScrollingState()
    private var rect: CGRect = .zero
    private var screen: NSScreen?
    private var panel: NSPanel?
    private var border: NSWindow?
    private var loop: Task<Void, Never>?
    private var strips: [CGImage] = []
    private var last: CGImage?
    private let maxHeightPx = 40_000

    func start() {
        SelectionOverlay.begin(mode: .scrolling) { [weak self] r in
            guard let r else { return }
            self?.start(rect: r.rect, screen: r.screen)
        }
    }

    func start(rect: CGRect, screen: NSScreen) {
        guard panel == nil else { return }
        self.rect = rect
        self.screen = screen
        strips = []; last = nil
        state.frames = 0; state.height = 0; state.preview = nil; state.running = false
        showBorder()
        showPanel()
    }

    func toggleRunning() {
        if state.running { stopLoop() } else { startLoop() }
    }

    private func startLoop() {
        guard let screen else { return }
        state.running = true
        let rect = self.rect
        loop = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.state.running {
                if self.state.autoScroll { self.postScroll() ; try? await Task.sleep(nanoseconds: 280_000_000) }
                if let img = try? await ScreenCapturer.capture(rect: rect, on: screen, showCursor: false) {
                    let reached = await self.ingest(img)
                    if reached { self.state.running = false; Toast.show("Altura máxima atingida", symbol: "exclamationmark.triangle"); break }
                }
                try? await Task.sleep(nanoseconds: self.state.autoScroll ? 60_000_000 : 150_000_000)
            }
        }
    }

    private func stopLoop() {
        state.running = false
        loop?.cancel(); loop = nil
    }

    /// Rolagem sintética da área (requer Acessibilidade), SEM mover o mouse.
    /// Antes o evento ia pela fila HID com posição no centro da área, e o macOS
    /// levava o cursor até lá a cada rolagem: o mouse ficava preso no centro.
    private func postScroll() {
        let center = Geo.flip(CGPoint(x: rect.midX, y: rect.midY))
        let amount = Int32(-(rect.height * 0.45))
        guard let ev = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: amount, wheel2: 0, wheel3: 0) else { return }
        if rect.contains(NSEvent.mouseLocation) {
            // Mouse já está sobre a área: rola onde ele está, sem reposicionar.
            ev.location = CGEvent(source: nil)?.location ?? center
            ev.post(tap: .cghidEventTap)
        } else if let pid = Self.ownerPID(at: center) {
            // Mouse fora (no painel, por ex.): entrega direto ao app da área; o cursor não se move.
            ev.location = center
            ev.postToPid(pid)
        }
    }

    /// App dono da janela mais à frente no ponto (coordenadas globais, origem no topo), ignorando o CodeShot.
    private static func ownerPID(at p: CGPoint) -> pid_t? {
        let me = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for w in list {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.contains(p) else { continue }
            return pid
        }
        return nil
    }

    /// Retorna `true` se atingiu o limite de altura.
    private func ingest(_ img: CGImage) async -> Bool {
        guard let prev = last else {
            strips = [img]; last = img
            update(); return false
        }
        let dy = await Task.detached(priority: .userInitiated) { Self.offset(prev: prev, next: img) }.value
        guard let dy, dy > 2, dy < img.height - 4 else { return false }
        // faixa nova = parte de baixo do quadro novo, altura dy
        if let strip = img.cropping(to: CGRect(x: 0, y: img.height - dy, width: img.width, height: dy)) {
            strips.append(strip)
        }
        last = img
        update()
        return state.height >= maxHeightPx
    }

    private func update() {
        state.frames = strips.count
        state.height = strips.reduce(0) { $0 + $1.height }
        if let s = stitched(maxHeight: 1600) { state.preview = NSImage(cgImage: s, size: .zero) }
    }

    nonisolated static func offset(prev: CGImage, next: CGImage) -> Int? {
        let req = VNTranslationalImageRegistrationRequest(targetedCGImage: next)
        let handler = VNImageRequestHandler(cgImage: prev, options: [:])
        var candidate: Int?
        if (try? handler.perform([req])) != nil, let obs = req.results?.first {
            let ty = obs.alignmentTransform.ty
            if abs(obs.alignmentTransform.tx) < 4 { candidate = Int(abs(ty).rounded()) }
        }
        // verifica/afina por comparação de linhas (±3 px)
        let rowsPrev = rowSignatures(prev), rowsNext = rowSignatures(next)
        func score(_ d: Int) -> Double {
            guard d > 0, d < rowsPrev.count - 8 else { return .infinity }
            var s = 0.0; var n = 0
            var r = 0
            while r + d < rowsPrev.count && r < rowsNext.count { s += rowDiff(rowsPrev[r + d], rowsNext[r]); n += 1; r += 2 }
            return n > 0 ? s / Double(n) : .infinity
        }
        if let c = candidate, c > 0 {
            let best = (max(1, c - 3)...(c + 3)).min { score($0) < score($1) }!
            if score(best) < 6 { return best }
        }
        // sem candidato confiável: busca grosseira
        let h = rowsPrev.count
        var bestD = 0, bestS = Double.infinity
        var d = 4
        while d < h - 16 { let s = score(d); if s < bestS { bestS = s; bestD = d }; d += 2 }
        if bestS < 4 { return (max(1, bestD - 2)...(bestD + 2)).min { score($0) < score($1) } }
        return nil
    }

    private nonisolated static func rowSignatures(_ img: CGImage) -> [[UInt8]] {
        let w = 48, h = img.height
        var buf = [UInt8](repeating: 0, count: w * h)
        buf.withUnsafeMutableBytes { p in
            guard let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        // buffer do CGContext tem a linha 0 no topo da imagem
        return (0..<h).map { Array(buf[($0 * w)..<($0 * w + w)]) }
    }

    private nonisolated static func rowDiff(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var s = 0
        for i in 0..<min(a.count, b.count) { s += abs(Int(a[i]) - Int(b[i])) }
        return Double(s) / Double(max(1, a.count))
    }

    private func stitched(maxHeight: Int? = nil) -> CGImage? {
        guard let first = strips.first else { return nil }
        let w = first.width
        let total = strips.reduce(0) { $0 + $1.height }
        let f = maxHeight.map { min(1, CGFloat($0) / CGFloat(total)) } ?? 1
        guard let ctx = ImageOps.context(width: Int(CGFloat(w) * f), height: Int(CGFloat(total) * f)) else { return nil }
        var y = CGFloat(total) * f
        for s in strips {
            let h = CGFloat(s.height) * f
            y -= h
            ctx.draw(s, in: CGRect(x: 0, y: y, width: CGFloat(s.width) * f, height: h))
        }
        return ctx.makeImage()
    }

    func finish() {
        stopLoop()
        let img = stitched()
        let scale = screen?.backingScaleFactor ?? 2
        teardown()
        guard let img else { return }
        CaptureDelivery.deliverImage(img, scale: scale, context: FileNaming.Context(), actions: nil)
    }

    func cancel() { stopLoop(); teardown() }

    private func teardown() {
        panel?.orderOut(nil); panel = nil
        border?.orderOut(nil); border = nil
        strips = []; last = nil
    }

    // MARK: UI

    private func showBorder() {
        let f = rect.insetBy(dx: -3, dy: -3)
        let w = NSWindow(contentRect: f, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false; w.backgroundColor = .clear; w.ignoresMouseEvents = true; w.level = .statusBar
        let v = NSView(frame: CGRect(origin: .zero, size: f.size))
        v.wantsLayer = true
        v.layer?.borderColor = NSColor.controlAccentColor.cgColor
        v.layer?.borderWidth = 2
        w.contentView = v
        w.orderFrontRegardless()
        border = w
    }

    private func showPanel() {
        guard let screen else { return }
        let view = NSHostingView(rootView: ScrollingPanelView(state: state, coordinator: self))
        let size = CGSize(width: 220, height: 360)
        var x = rect.maxX + 16
        if x + size.width > screen.visibleFrame.maxX { x = rect.minX - size.width - 16 }
        x = max(screen.visibleFrame.minX + 8, x)
        let y = min(max(screen.visibleFrame.minY + 8, rect.midY - size.height / 2), screen.visibleFrame.maxY - size.height - 8)
        let p = KeyPanel(contentRect: CGRect(x: x, y: y, width: size.width, height: size.height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.level = .statusBar; p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.onEscape = { MainActor.assumeIsolated { ScrollingCaptureCoordinator.shared.cancel() } }
        p.contentView = view
        p.orderFrontRegardless()
        panel = p
    }
}

private struct ScrollingPanelView: View {
    @ObservedObject var state: ScrollingState
    let coordinator: ScrollingCaptureCoordinator

    var body: some View {
        VStack(spacing: 10) {
            Text("Captura com Rolagem").font(.headline)
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.25))
                if let p = state.preview { Image(nsImage: p).resizable().aspectRatio(contentMode: .fit).padding(4) }
                else { Text(state.running ? "Role o conteúdo…" : "Clique em Iniciar e role devagar").font(.caption).multilineTextAlignment(.center).padding() }
            }
            .frame(maxHeight: .infinity)
            Text("\(state.frames) faixas · \(state.height) px").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Toggle("Rolagem automática", isOn: $state.autoScroll).font(.caption)
                .onChange(of: state.autoScroll) { _, on in if on && !Permissions.isGranted(.accessibility) { Permissions.request(.accessibility) } }
            HStack {
                Button(state.running ? "Pausar" : "Iniciar") { coordinator.toggleRunning() }
                Button("Concluir") { coordinator.finish() }.buttonStyle(.borderedProminent).disabled(state.frames == 0)
            }
            Button("Cancelar") { coordinator.cancel() }.buttonStyle(.borderless).font(.caption)
        }
        .padding(14)
        .frame(width: 220, height: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
