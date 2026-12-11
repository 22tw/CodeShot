import AppKit
import Carbon

/// Toda ação que pode ser disparada pelo menu, por atalho global ou pela URL scheme.
enum AppAction: String, CaseIterable, Identifiable {
    case allInOne = "all-in-one"
    case captureArea = "capture-area"
    case capturePreviousArea = "capture-previous-area"
    case captureFullscreen = "capture-fullscreen"
    case captureWindow = "capture-window"
    case selfTimer = "self-timer"
    case scrollingCapture = "scrolling-capture"
    case captureText = "capture-text"
    case copyArea = "copy-area"
    case copyWindow = "copy-window"
    case copyFullscreen = "copy-fullscreen"
    case recordScreen = "record-screen"
    case recordGIF = "record-gif"
    case openAnnotate = "open-annotate"
    case openFromClipboard = "open-from-clipboard"
    case pinToScreen = "pin"
    case history = "open-history"
    case toggleDesktopIcons = "toggle-desktop-icons"
    case restoreRecentlyClosed = "restore-recently-closed"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allInOne: return "All-In-One"
        case .captureArea: return "Capturar Área"
        case .capturePreviousArea: return "Capturar Área Anterior"
        case .captureFullscreen: return "Capturar Tela Cheia"
        case .captureWindow: return "Capturar Janela"
        case .selfTimer: return "Self-Timer"
        case .scrollingCapture: return "Captura com Rolagem"
        case .captureText: return "Capturar Texto (OCR)"
        case .copyArea: return "Copiar Área"
        case .copyWindow: return "Copiar Janela"
        case .copyFullscreen: return "Copiar Tela Cheia"
        case .recordScreen: return "Gravar Tela"
        case .recordGIF: return "Gravar GIF"
        case .openAnnotate: return "Abrir no Editor…"
        case .openFromClipboard: return "Abrir da Área de Transferência"
        case .pinToScreen: return "Fixar na Tela…"
        case .history: return "Histórico de Capturas…"
        case .toggleDesktopIcons: return "Ocultar/Mostrar Ícones do Desktop"
        case .restoreRecentlyClosed: return "Restaurar Fechado Recentemente"
        }
    }

    var symbol: String {
        switch self {
        case .allInOne: return "plus.viewfinder"
        case .captureArea: return "rectangle.dashed"
        case .capturePreviousArea: return "arrow.counterclockwise.circle"
        case .captureFullscreen: return "display"
        case .captureWindow: return "macwindow"
        case .selfTimer: return "timer"
        case .scrollingCapture: return "scroll"
        case .captureText: return "text.viewfinder"
        case .copyArea: return "rectangle.dashed.and.paperclip"
        case .copyWindow: return "macwindow.on.rectangle"
        case .copyFullscreen: return "doc.on.clipboard"
        case .recordScreen: return "record.circle"
        case .recordGIF: return "photo.stack"
        case .openAnnotate: return "pencil.and.outline"
        case .openFromClipboard: return "doc.on.clipboard"
        case .pinToScreen: return "pin"
        case .history: return "clock.arrow.circlepath"
        case .toggleDesktopIcons: return "eye.slash"
        case .restoreRecentlyClosed: return "arrow.uturn.backward.circle"
        }
    }

    /// Atalhos padrão (podem ser alterados em Configurações › Atalhos).
    var defaultCombo: KeyCombo? {
        let cs = UInt32(cmdKey | shiftKey)
        let ccs = UInt32(cmdKey | shiftKey | controlKey)
        switch self {
        case .allInOne: return KeyCombo(keyCode: UInt32(kVK_ANSI_1), carbonModifiers: cs, display: "⇧⌘1")
        case .captureArea: return KeyCombo(keyCode: UInt32(kVK_ANSI_2), carbonModifiers: cs, display: "⇧⌘2")
        case .captureWindow: return KeyCombo(keyCode: UInt32(kVK_ANSI_6), carbonModifiers: cs, display: "⇧⌘6")
        case .capturePreviousArea: return KeyCombo(keyCode: UInt32(kVK_ANSI_7), carbonModifiers: cs, display: "⇧⌘7")
        case .captureText: return KeyCombo(keyCode: UInt32(kVK_ANSI_8), carbonModifiers: cs, display: "⇧⌘8")
        case .captureFullscreen: return KeyCombo(keyCode: UInt32(kVK_ANSI_9), carbonModifiers: cs, display: "⇧⌘9")
        case .recordScreen: return KeyCombo(keyCode: UInt32(kVK_ANSI_0), carbonModifiers: cs, display: "⇧⌘0")
        case .copyArea: return KeyCombo(keyCode: UInt32(kVK_ANSI_2), carbonModifiers: ccs, display: "⌃⇧⌘2")
        case .copyWindow: return KeyCombo(keyCode: UInt32(kVK_ANSI_6), carbonModifiers: ccs, display: "⌃⇧⌘6")
        case .copyFullscreen: return KeyCombo(keyCode: UInt32(kVK_ANSI_9), carbonModifiers: ccs, display: "⌃⇧⌘9")
        default: return nil
        }
    }

    /// Grupos do menu da barra superior.
    static let menuGroups: [[AppAction]] = [
        [.allInOne],
        [.captureArea, .capturePreviousArea, .captureFullscreen, .captureWindow, .selfTimer, .scrollingCapture, .captureText],
        [.copyArea, .copyWindow, .copyFullscreen],
        [.recordScreen, .recordGIF],
        [.openAnnotate, .openFromClipboard, .pinToScreen, .history, .restoreRecentlyClosed],
        [.toggleDesktopIcons],
    ]
}

/// Ponto único de despacho de ações.
@MainActor
enum AppCoordinator {
    static func perform(_ action: AppAction, params: [String: String] = [:], fromShortcut: Bool = false) {
        switch action {
        case .allInOne: CaptureCoordinator.shared.allInOne()
        case .captureArea: CaptureCoordinator.shared.captureArea(params: params)
        case .capturePreviousArea: CaptureCoordinator.shared.capturePreviousArea()
        case .captureFullscreen: CaptureCoordinator.shared.captureFullscreen(params: params)
        case .captureWindow: CaptureCoordinator.shared.captureWindow()
        case .selfTimer: CaptureCoordinator.shared.selfTimer()
        case .scrollingCapture: ScrollingCaptureCoordinator.shared.start()
        case .captureText: CaptureCoordinator.shared.captureText()
        case .copyArea: CaptureCoordinator.shared.captureArea(forced: [.copy])
        case .copyWindow: CaptureCoordinator.shared.captureWindow(forced: [.copy])
        case .copyFullscreen: CaptureCoordinator.shared.captureFullscreen(forced: [.copy])
        case .recordScreen: RecordingCoordinator.shared.toggle(gif: false)
        case .recordGIF: RecordingCoordinator.shared.toggle(gif: true)
        case .openAnnotate:
            if let p = params["filepath"] { AnnotateWindowController.open(url: URL(fileURLWithPath: p)) }
            else { FilePrompts.openImage { AnnotateWindowController.open(url: $0) } }
        case .openFromClipboard:
            if let img = ImageOps.imageFromPasteboard() { AnnotateWindowController.open(image: img, scale: 1) }
            else { Toast.show("Nenhuma imagem na área de transferência") }
        case .pinToScreen:
            if let p = params["filepath"], let img = ImageOps.load(URL(fileURLWithPath: p)) { PinWindowController.show(image: img.image, scale: img.scale) }
            else { FilePrompts.openImage { url in if let img = ImageOps.load(url) { PinWindowController.show(image: img.image, scale: img.scale) } } }
        case .history: HistoryWindowController.show()
        case .toggleDesktopIcons: DesktopIconsController.shared.toggle()
        case .restoreRecentlyClosed: QuickAccessManager.shared.restoreRecentlyClosed()
        }
    }
}
