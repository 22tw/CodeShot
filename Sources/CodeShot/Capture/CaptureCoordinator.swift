import AppKit

/// Orquestra os modos de captura estática.
@MainActor
final class CaptureCoordinator {
    static let shared = CaptureCoordinator()

    // MARK: Modos

    func allInOne() {
        let initial = Prefs.bool(PK.rememberLastArea) ? Prefs.rect(PK.lastArea) : nil
        SelectionOverlay.begin(mode: .allInOne, initial: initial) { [weak self] r in self?.handle(r) }
    }

    func captureArea(params: [String: String] = [:], forced: Set<AfterAction>? = nil) {
        if let r = Self.rect(from: params) {
            guard let s = Geo.screen(for: r) else { return }
            let ignore = Prefs.bool(PK.ignoreAfterForDirectShortcuts)
            captureLive(rect: r.intersection(s.frame), screen: s, actions: ignore ? [.save] : nil)
            return
        }
        SelectionOverlay.begin(mode: .area) { [weak self] r in self?.handle(r, forced: forced) }
    }

    func capturePreviousArea() {
        guard let r = Prefs.rect(PK.lastArea), let s = Geo.screen(for: r) else { captureArea(); return }
        captureLive(rect: r.intersection(s.frame), screen: s)
    }

    func captureFullscreen(params: [String: String] = [:], forced: Set<AfterAction>? = nil) {
        guard Permissions.ensureScreen() else { return }
        var screen = Geo.screenUnderMouse()
        if let d = params["display"], let i = Int(d), i >= 1, i <= NSScreen.screens.count { screen = NSScreen.screens[i - 1] }
        captureLive(rect: screen.frame, screen: screen, actions: forced)
    }

    func captureWindow(forced: Set<AfterAction>? = nil) {
        let ctx = FileNaming.Context()
        WindowPicker.begin { [weak self] picked in
            guard let self, let picked else { return }
            Task { @MainActor in await self.captureWindow(picked, context: ctx, actions: forced) }
        }
    }

    func selfTimer() {
        SelectionOverlay.begin(mode: .timer) { [weak self] r in self?.handle(r) }
    }

    func captureText() {
        SelectionOverlay.begin(mode: .ocr) { [weak self] r in self?.handle(r) }
    }

    // MARK: Resultado da seleção

    private func handle(_ result: SelectionResult?, forced: Set<AfterAction>? = nil) {
        guard let r = result else { return }
        Prefs.setRect(r.rect, PK.lastArea)
        switch r.action {
        case .capture: deliverSelection(r, actions: forced)
        case .copy: deliverSelection(r, actions: [.copy])
        case .annotate: deliverSelection(r, actions: [.annotate])
        case .pin: deliverSelection(r, actions: [.pin])
        case .ocr:
            Task { @MainActor in
                guard let img = await image(for: r) else { return }
                await runOCR(img)
            }
        case .timer:
            Countdown.run(seconds: Prefs.int(PK.selfTimerInterval), on: r.screen) { [weak self] go in
                if go { self?.captureLive(rect: r.rect, screen: r.screen) }
            }
        case .scrolling: ScrollingCaptureCoordinator.shared.start(rect: r.rect, screen: r.screen)
        case .video: RecordingCoordinator.shared.begin(rect: r.rect, screen: r.screen, gif: false)
        case .gif: RecordingCoordinator.shared.begin(rect: r.rect, screen: r.screen, gif: true)
        }
    }

    private func image(for r: SelectionResult) async -> CGImage? {
        if let f = r.frozen { return f }
        return try? await ScreenCapturer.capture(rect: r.rect, on: r.screen, showCursor: Prefs.bool(PK.captureCursor))
    }

    private func deliverSelection(_ r: SelectionResult, actions: Set<AfterAction>?) {
        let ctx = FileNaming.Context()
        Task { @MainActor in
            guard let img = await image(for: r) else { Sound.play(.error); return }
            CaptureDelivery.deliverImage(img, scale: r.screen.backingScaleFactor, context: ctx, actions: actions)
        }
    }

    /// Captura "ao vivo" (sem tela congelada), ocultando ícones do desktop se configurado.
    func captureLive(rect: CGRect, screen: NSScreen, actions: Set<AfterAction>? = nil) {
        guard Permissions.ensureScreen() else { return }
        let ctx = FileNaming.Context()
        DesktopIconsController.shared.withHiddenIcons { restore in
            Task { @MainActor in
                defer { restore() }
                do {
                    let img = try await ScreenCapturer.capture(rect: rect, on: screen, showCursor: Prefs.bool(PK.captureCursor))
                    CaptureDelivery.deliverImage(img, scale: screen.backingScaleFactor, context: ctx, actions: actions)
                } catch {
                    Sound.play(.error)
                    Toast.show("Falha na captura: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill", duration: 3)
                }
            }
        }
    }

    private func captureWindow(_ w: PickedWindow, context: FileNaming.Context, actions: Set<AfterAction>?) async {
        var ctx = context
        ctx.appName = w.appName
        ctx.windowTitle = w.title
        do {
            let shadow = Prefs.bool(PK.windowShadow) && !w.option
            let (img, scale) = try await ScreenCapturer.captureWindow(id: w.id, shadow: shadow)
            var mode = Prefs.int(PK.windowBackground)           // 0 wallpaper, 1 transparente, 2 cor
            if w.shift { mode = (mode == 1) ? 0 : 1 }              // ⇧ alterna transparente ⇄ papel de parede
            var out = img
            if mode != 1 {
                let pad = CGFloat(Prefs.double(PK.windowPadding)) * scale
                let screen = Geo.screen(for: w.frame) ?? Geo.screenUnderMouse()
                out = ImageOps.composeWindow(img,
                                             background: mode == 0 ? ImageOps.desktopWallpaper(for: screen) : nil,
                                             color: mode == 2 ? (NSColor(hex: Prefs.string(PK.plainColorHex)) ?? .systemBlue) : nil,
                                             padding: pad)
            }
            CaptureDelivery.deliverImage(out, scale: scale, context: ctx, actions: actions, forcePNG: mode == 1)
        } catch {
            Sound.play(.error)
            Toast.show("Falha ao capturar janela: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill", duration: 3)
        }
    }

    func runOCR(_ img: CGImage) async {
        do {
            let res = try await OCRService.recognize(img)
            guard !res.text.isEmpty else { Toast.show("Nenhum texto encontrado", symbol: "text.viewfinder"); return }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(res.text, forType: .string)
            Sound.play(.done)
            if let first = res.links.first {
                Toast.show("Texto copiado · \(res.links.count) link(s) — clique para abrir", symbol: "link", duration: 4) {
                    NSWorkspace.shared.open(first)
                }
            } else {
                Toast.show("Texto copiado (\(res.text.count) caracteres)", symbol: "text.viewfinder")
            }
        } catch {
            Toast.show("OCR falhou: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill")
        }
    }

    /// Parâmetros URL: x, y, width, height em pontos, origem no topo-esquerdo da tela principal.
    static func rect(from p: [String: String]) -> CGRect? {
        guard let x = p["x"].flatMap(Double.init), let y = p["y"].flatMap(Double.init),
              let w = p["width"].flatMap(Double.init), let h = p["height"].flatMap(Double.init), w > 1, h > 1 else { return nil }
        return Geo.flip(CGRect(x: x, y: y, width: w, height: h))
    }
}
