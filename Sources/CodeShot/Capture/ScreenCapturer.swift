import AppKit
import ScreenCaptureKit

/// Captura estática via ScreenCaptureKit (`SCScreenshotManager`, macOS 14+).
enum ScreenCapturer {
    nonisolated(unsafe) private static var cached: (content: SCShareableContent, at: Date)?

    /// Lista de telas/apps. Para telas, um cache curto evita ~100–300 ms por captura;
    /// janelas sempre pedem lista nova (`fresh`).
    static func content(fresh: Bool = false) async throws -> SCShareableContent {
        if !fresh, let c = cached, Date().timeIntervalSince(c.at) < 60 { return c.content }
        let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        cached = (c, Date())
        return c
    }

    /// Aquece o cache (só se já houver permissão, para não disparar o pedido do sistema).
    static func prewarm() {
        guard CGPreflightScreenCaptureAccess() else { return }
        Task { _ = try? await content(fresh: true) }
    }

    static func ownApps(_ c: SCShareableContent) -> [SCRunningApplication] {
        let pid = ProcessInfo.processInfo.processIdentifier
        return c.applications.filter { $0.processID == pid }
    }

    static func display(for screen: NSScreen, in c: SCShareableContent) throws -> SCDisplay {
        let id = Geo.displayID(screen)
        guard let d = c.displays.first(where: { $0.displayID == id }) else { throw CaptureError.noDisplay }
        return d
    }

    /// Captura um retângulo (coordenadas globais do AppKit) de uma tela. O próprio CodeShot é excluído.
    /// `nativeColor`: mantém o espaço de cor da tela (a tela congelada fica idêntica à real, sem "piscar" de cor).
    static func capture(rect: CGRect, on screen: NSScreen, showCursor: Bool, nativeColor: Bool = false) async throws -> CGImage {
        var c = try await content()
        if (try? display(for: screen, in: c)) == nil { c = try await content(fresh: true) }   // tela nova conectada
        let display = try display(for: screen, in: c)
        let filter = SCContentFilter(display: display, excludingApplications: ownApps(c), exceptingWindows: [])
        let cfg = SCStreamConfiguration()
        let local = CGRect(x: rect.minX - screen.frame.minX,
                           y: screen.frame.maxY - rect.maxY,
                           width: rect.width, height: rect.height)
        cfg.sourceRect = local
        let scale = screen.backingScaleFactor
        cfg.width = Int((local.width * scale).rounded())
        cfg.height = Int((local.height * scale).rounded())
        cfg.showsCursor = showCursor
        if !nativeColor { cfg.colorSpaceName = CGColorSpace.sRGB }
        let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        prewarm()   // renova o cache para a próxima captura
        return img
    }

    static func captureFull(_ screen: NSScreen, showCursor: Bool, nativeColor: Bool = false) async throws -> CGImage {
        try await capture(rect: screen.frame, on: screen, showCursor: showCursor, nativeColor: nativeColor)
    }

    /// Captura uma janela isolada (com ou sem sombra, fundo transparente).
    static func captureWindow(id: CGWindowID, shadow: Bool) async throws -> (CGImage, CGFloat) {
        let c = try await content(fresh: true)
        guard let w = c.windows.first(where: { $0.windowID == id }) else { throw CaptureError.noWindow }
        let filter = SCContentFilter(desktopIndependentWindow: w)
        let cfg = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        cfg.ignoreShadowsSingleWindow = !shadow
        cfg.showsCursor = false
        cfg.shouldBeOpaque = false
        cfg.colorSpaceName = CGColorSpace.sRGB
        cfg.width = Int((filter.contentRect.width * scale).rounded())
        cfg.height = Int((filter.contentRect.height * scale).rounded())
        let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        return (img, scale)
    }
}
