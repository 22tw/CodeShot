import AppKit
import ScreenCaptureKit
import SwiftUI

final class RecordingState: ObservableObject {
    @Published var elapsed: TimeInterval = 0
    @Published var paused = false
    @Published var gif = false
}

/// Fluxo de gravação: seleção → contagem → overlays → SCStream → controles → entrega.
@MainActor
final class RecordingCoordinator {
    static let shared = RecordingCoordinator()

    private(set) var isRecording = false
    private var starting = false
    private var recorder: ScreenRecorder?
    private let state = RecordingState()
    private var rect: CGRect = .zero
    private var screen: NSScreen?
    private var controls: NSPanel?
    private var dimWindows: [NSWindow] = []
    private var border: NSWindow?
    private var clicks: ClickHighlighter?
    private var keys: KeystrokeOverlay?
    private var timer: Timer?
    private var accumulated: TimeInterval = 0
    private var segmentStart: Date?

    func toggle(gif: Bool) {
        if isRecording { stop(); return }
        let initial = Prefs.rect(PK.lastRecordingArea)
        // Abre a preparação: a gravação só começa no botão "Gravar" (ou ↩).
        SelectionOverlay.begin(mode: .recording, initial: initial, recordGIF: gif) { [weak self] r in
            guard let r else { return }
            self?.begin(rect: r.rect, screen: r.screen, gif: r.action == .gif)
        }
    }

    func begin(rect: CGRect, screen: NSScreen, gif: Bool) {
        guard !isRecording, !starting, Permissions.ensureScreen() else { return }
        starting = true
        self.rect = rect.intersection(screen.frame).integral
        self.screen = screen
        state.gif = gif
        if rect != screen.frame { Prefs.setRect(self.rect, PK.lastRecordingArea) }
        let secs = Prefs.bool(PK.showCountdown) ? 3 : 0
        Countdown.run(seconds: secs, on: screen) { [weak self] go in
            guard let self else { return }
            guard go else { self.starting = false; return }
            Task { @MainActor in await self.startCapture() }
        }
    }

    private func startCapture() async {
        guard let screen else { return }
        // Overlays incluídos no vídeo
        var included: [NSWindow] = []
        if Prefs.bool(PK.highlightClicks) {
            let c = ClickHighlighter(screen: screen)
            if c.start() { clicks = c; included.append(c.window) } else { warnAccessibility() }
        }
        if Prefs.bool(PK.showKeystrokes) {
            let k = KeystrokeOverlay(area: rect)
            if k.start() { keys = k; included.append(k.window) } else { warnAccessibility() }
        }
        // Overlays excluídos (pertencem ao CodeShot, que é excluído do filtro)
        if Prefs.bool(PK.dimScreen) && rect != screen.frame { showDim(screen) }
        if rect != screen.frame { showBorder() }

        do {
            let content = try await ScreenCapturer.content()
            let display = try ScreenCapturer.display(for: screen, in: content)
            let ids = Set(included.map { CGWindowID($0.windowNumber) })
            let excepting = content.windows.filter { ids.contains($0.windowID) }
            let filter = SCContentFilter(display: display, excludingApplications: ScreenCapturer.ownApps(content), exceptingWindows: excepting)

            let local = CGRect(x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
            var scale = Prefs.bool(PK.downscaleRetinaVideo) ? 1 : screen.backingScaleFactor
            let maxRes = CGFloat(Prefs.int(PK.maxResolution))
            if maxRes > 0, local.height * scale > maxRes { scale = maxRes / local.height }
            func even(_ v: CGFloat) -> CGFloat { CGFloat(max(2, Int(v.rounded()) & ~1)) }
            let size = CGSize(width: even(local.width * scale), height: even(local.height * scale))

            let gif = state.gif
            let opts = ScreenRecorder.Options(
                filter: filter, sourceRect: local, pixelSize: size,
                fps: gif ? max(Prefs.int(PK.gifFPS), 10) : Prefs.int(PK.videoFPS),
                showCursor: Prefs.bool(PK.showCursorInVideo),
                systemAudio: !gif && Prefs.bool(PK.recordSystemAudio),
                mic: !gif && Prefs.bool(PK.recordMic) && Permissions.isGranted(.microphone),
                micDeviceID: Prefs.string(PK.micDeviceID),
                mono: Prefs.bool(PK.recordMono))
            if !gif && Prefs.bool(PK.recordMic) && !Permissions.isGranted(.microphone) { Permissions.request(.microphone) }
            let rec = ScreenRecorder(options: opts)
            rec.onError = { err in Task { @MainActor in Toast.show("Gravação interrompida: \(err.localizedDescription)", symbol: "exclamationmark.triangle.fill", duration: 4); RecordingCoordinator.shared.stop() } }
            try await rec.start()
            recorder = rec
        } catch {
            cleanupOverlays()
            starting = false
            Toast.show("Não foi possível gravar: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill", duration: 4)
            return
        }

        isRecording = true
        starting = false
        accumulated = 0
        segmentStart = Date()
        state.paused = false
        state.elapsed = 0
        if Prefs.bool(PK.doNotDisturb) { FocusMode.run(shortcut: Prefs.string(PK.dndOnShortcut)) }
        Sound.play(.start)
        if Prefs.bool(PK.showRecordingControls) { showControls() }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { RecordingCoordinator.shared.tick() }
        }
        tick()
    }

    private func tick() {
        let e = accumulated + (segmentStart.map { Date().timeIntervalSince($0) } ?? 0)
        state.elapsed = e
        MenuBarController.shared.setRecording(elapsed: Self.format(e))
    }

    static func format(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    // MARK: Controles

    func togglePause() {
        guard let recorder else { return }
        if state.paused {
            recorder.resume(); segmentStart = Date(); state.paused = false
        } else {
            recorder.pause()
            accumulated += segmentStart.map { Date().timeIntervalSince($0) } ?? 0
            segmentStart = nil
            state.paused = true
        }
        tick()
    }

    func stop() {
        guard isRecording, let rec = recorder else { return }
        let gif = state.gif
        finishUI()
        Task { @MainActor in
            guard let url = await rec.stop() else { Toast.show("Nada foi gravado", symbol: "exclamationmark.triangle.fill"); return }
            Sound.play(.stop)
            if gif { await exportGIF(from: url) } else { CaptureDelivery.deliverRecording(url, kind: .video) }
        }
    }

    func trash() {
        guard isRecording, let rec = recorder else { return }
        finishUI()
        Task { await rec.discard() }
        Toast.show("Gravação descartada", symbol: "trash")
    }

    func restart() {
        guard isRecording, let rec = recorder, let screen else { return }
        let r = rect, gif = state.gif
        finishUI()
        Task { @MainActor in
            await rec.discard()
            begin(rect: r, screen: screen, gif: gif)
        }
    }

    private func finishUI() {
        isRecording = false
        recorder = nil
        timer?.invalidate(); timer = nil
        controls?.orderOut(nil); controls = nil
        cleanupOverlays()
        MenuBarController.shared.setRecording(elapsed: nil)
        if Prefs.bool(PK.doNotDisturb) { FocusMode.run(shortcut: Prefs.string(PK.dndOffShortcut)) }
    }

    private func cleanupOverlays() {
        clicks?.stop(); clicks = nil
        keys?.stop(); keys = nil
        dimWindows.forEach { $0.orderOut(nil) }; dimWindows.removeAll()
        border?.orderOut(nil); border = nil
    }

    private func exportGIF(from url: URL) async {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("codeshot-\(UUID().uuidString).gif")
        Toast.show("Gerando GIF…", symbol: "photo.stack", duration: 30)
        do {
            try await GIFExporter.export(video: url, to: out, fps: Prefs.int(PK.gifFPS), maxWidth: Prefs.int(PK.gifMaxWidth),
                                         quality: Prefs.double(PK.gifQuality))
            try? FileManager.default.removeItem(at: url)
            CaptureDelivery.deliverRecording(out, kind: .gif)
            Toast.show("GIF pronto", symbol: "photo.stack")
        } catch {
            Toast.show("Falha ao gerar GIF: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill", duration: 4)
        }
    }

    private func warnAccessibility() {
        Toast.show("Conceda Acessibilidade/Monitoramento de Entrada para cliques e teclas", symbol: "hand.raised.fill", duration: 4) {
            Permissions.request(.accessibility)
        }
    }

    // MARK: Janelas auxiliares (excluídas do vídeo)

    private func showDim(_ screen: NSScreen) {
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.setFrame(screen.frame, display: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .floating
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let v = DimView(frame: CGRect(origin: .zero, size: screen.frame.size))
        v.hole = rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        w.contentView = v
        w.orderFrontRegardless()
        dimWindows.append(w)
    }

    private func showBorder() {
        let f = rect.insetBy(dx: -3, dy: -3)
        let w = NSWindow(contentRect: f, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .statusBar
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let v = NSView(frame: CGRect(origin: .zero, size: f.size))
        v.wantsLayer = true
        v.layer?.borderColor = NSColor.systemRed.withAlphaComponent(0.8).cgColor
        v.layer?.borderWidth = 2
        v.layer?.cornerRadius = 3
        w.contentView = v
        w.orderFrontRegardless()
        border = w
    }

    private func showControls() {
        guard let screen else { return }
        let view = NSHostingView(rootView: RecordingControlsView(state: state))
        let size = view.fittingSize
        var o = CGPoint(x: rect.midX - size.width / 2, y: rect.minY - size.height - 12)
        if o.y < screen.visibleFrame.minY + 4 { o.y = rect.minY + 12 }
        o.x = min(max(screen.visibleFrame.minX + 8, o.x), screen.visibleFrame.maxX - size.width - 8)
        let p = NSPanel(contentRect: CGRect(origin: o, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .statusBar
        p.hasShadow = true
        p.animationBehavior = .none
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = view
        p.orderFrontRegardless()
        controls = p
    }
}

private final class DimView: NSView {
    var hole: CGRect = .zero
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(rect: bounds)
        p.append(NSBezierPath(rect: hole))
        p.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.5).setFill()
        p.fill()
    }
}

private struct RecordingControlsView: View {
    @ObservedObject var state: RecordingState
    private var rc: RecordingCoordinator { RecordingCoordinator.shared }

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 8) {
                Circle().fill(state.paused ? Color.orange : Color(red: 0.93, green: 0.22, blue: 0.24)).frame(width: 9, height: 9)
                Text(RecordingCoordinator.format(state.elapsed)).font(.system(size: 14, weight: .semibold).monospacedDigit())
                if state.gif {
                    Text("GIF").font(.system(size: 9, weight: .bold)).padding(.horizontal, 5).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.18)))
                }
                if state.paused { Text("Pausado").font(.system(size: 11, weight: .medium)).foregroundStyle(.orange) }
            }
            .padding(.horizontal, 10)
            Rectangle().fill(.white.opacity(0.14)).frame(width: 1, height: 30)
            tool(state.paused ? "play.fill" : "pause.fill", state.paused ? "Retomar" : "Pausar") { rc.togglePause() }
            tool("arrow.counterclockwise", "Reiniciar") { rc.restart() }
            tool("trash", "Descartar") { rc.trash() }
            Button { rc.stop() } label: {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 9, height: 9)
                    Text("Parar").font(.system(size: 13, weight: .semibold))
                }
                .padding(.horizontal, 14).frame(height: 36)
                .background(Capsule().fill(Color(red: 0.93, green: 0.22, blue: 0.24)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain).help("Parar e salvar (ou use o mesmo atalho da gravação)")
            .padding(.leading, 4)
        }
        .padding(6)
        .foregroundStyle(.white)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(white: 0.11).opacity(0.94))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1)))
        )
    }

    private func tool(_ s: String, _ title: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            VStack(spacing: 3) {
                Image(systemName: s).font(.system(size: 13, weight: .semibold)).frame(height: 16)
                Text(title).font(.system(size: 9, weight: .medium))
            }
            .frame(minWidth: 52).padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title)
    }
}
