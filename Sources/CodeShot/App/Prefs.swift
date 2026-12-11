import AppKit

/// Chaves de UserDefaults. Usadas tanto por `Prefs` quanto por `@AppStorage` nas telas de configuração.
enum PK {
    // Geral
    static let playSounds = "playSounds"
    static let autoUpdate = "autoUpdate"
    static let skippedVersion = "skippedVersion"
    static let exportLocation = "exportLocation"
    static let startAtLogin = "startAtLogin"
    static let hideIconsWhileCapturing = "hideIconsWhileCapturing"
    static let copyBehaviour = "copyBehaviour"            // 0 arquivo+imagem, 1 só imagem, 2 só arquivo
    static let afterScreenshot = "afterScreenshot"        // [String] de AfterAction
    static let afterRecording = "afterRecording"
    static let ignoreAfterForDirectShortcuts = "ignoreAfterForDirectShortcuts"

    // Papel de parede / fundo de janela / ícones do desktop
    static let windowBackground = "windowBackground"      // 0 wallpaper, 1 transparente, 2 cor sólida
    static let windowPadding = "windowPadding"
    static let plainColorHex = "plainColorHex"
    static let desktopCoverMode = "desktopCoverMode"      // 0 wallpaper atual, 1 cor sólida
    static let desktopCoverColorHex = "desktopCoverColorHex"

    // Capturas
    static let screenshotFormat = "screenshotFormat"      // png | jpeg | heic | tiff
    static let jpegQuality = "jpegQuality"
    static let downscaleRetina = "downscaleRetina"
    static let add2xSuffix = "add2xSuffix"
    static let captureCursor = "captureCursor"
    static let freezeScreen = "freezeScreen"
    static let crosshairMode = "crosshairMode"            // 0 sempre, 1 ao segurar ⌘, 2 desativadas
    static let showMagnifier = "showMagnifier"
    static let overlayDimOpacity = "overlayDimOpacity"    // 0…0.6
    static let addBorder = "addBorder"
    static let selfTimerInterval = "selfTimerInterval"
    static let windowShadow = "windowShadow"
    static let lastArea = "lastArea"
    static let rememberLastArea = "rememberLastArea"

    // OCR
    static let ocrKeepLineBreaks = "ocrKeepLineBreaks"
    static let ocrDetectLinks = "ocrDetectLinks"
    static let ocrLanguage = "ocrLanguage"

    // Pin
    static let pinRoundedCorners = "pinRoundedCorners"
    static let pinShadow = "pinShadow"
    static let pinBorder = "pinBorder"

    // Acesso rápido
    static let qaPosition = "qaPosition"                  // 0 esquerda, 1 direita
    static let qaFollowCursor = "qaFollowCursor"
    static let qaSize = "qaSize"
    static let qaAutoClose = "qaAutoClose"
    static let qaAutoCloseAction = "qaAutoCloseAction"    // 0 fechar, 1 salvar e fechar
    static let qaAutoCloseInterval = "qaAutoCloseInterval"
    static let qaCloseAfterDrag = "qaCloseAfterDrag"
    static let qaSaveAsk = "qaSaveAsk"

    // Histórico e arquivos
    static let historyRetentionDays = "historyRetentionDays" // 0 = não guardar
    static let fileNamePattern = "fileNamePattern"
    static let fileNameUTC = "fileNameUTC"
    static let fileNameRemoveIllegal = "fileNameRemoveIllegal"
    static let fileNameCounter = "fileNameCounter"
    static let askNameAfterCapture = "askNameAfterCapture"

    // Gravação
    static let videoFPS = "videoFPS"
    static let maxResolution = "maxResolution"            // 0 original, 1440, 1080, 720, 480
    static let downscaleRetinaVideo = "downscaleRetinaVideo"
    static let recordSystemAudio = "recordSystemAudio"
    static let recordMic = "recordMic"
    static let micDeviceID = "micDeviceID"
    static let recordMono = "recordMono"
    static let showCountdown = "showCountdown"
    static let dimScreen = "dimScreen"
    static let showRecordingControls = "showRecordingControls"
    static let showTimeInMenuBar = "showTimeInMenuBar"
    static let showCursorInVideo = "showCursorInVideo"
    static let highlightClicks = "highlightClicks"
    static let clickColorHex = "clickColorHex"
    static let clickStyle = "clickStyle"                  // 0 contorno, 1 preenchido
    static let clickSize = "clickSize"
    static let showKeystrokes = "showKeystrokes"
    static let keystrokesAllKeys = "keystrokesAllKeys"
    static let keystrokesPosition = "keystrokesPosition"  // 0..5 (TL, TC, TR, BL, BC, BR)
    static let keystrokesDark = "keystrokesDark"
    static let doNotDisturb = "doNotDisturb"
    static let dndOnShortcut = "dndOnShortcut"
    static let dndOffShortcut = "dndOffShortcut"
    static let openEditorAfterRecording = "openEditorAfterRecording"
    static let lastRecordingArea = "lastRecordingArea"
    static let gifFPS = "gifFPS"
    static let gifMaxWidth = "gifMaxWidth"
    static let gifQuality = "gifQuality"

    // Anotar
    static let annotateDrawShadow = "annotateDrawShadow"
    static let annotateInverseArrow = "annotateInverseArrow"
    static let annotateSmoothDrawing = "annotateSmoothDrawing"
    static let annotateAutoExpand = "annotateAutoExpand"
    static let annotateAlwaysOnTop = "annotateAlwaysOnTop"
    static let annotateCloseAfterExport = "annotateCloseAfterExport"
    static let annotateLastColorHex = "annotateLastColorHex"
    static let annotateLastWidth = "annotateLastWidth"

    // Avançado
    static let allowURLScheme = "allowURLScheme"
    static let onboardingDone = "onboardingDone"
}

enum Prefs {
    static let d = UserDefaults.standard

    static func registerDefaults() {
        d.register(defaults: [
            PK.playSounds: true,
            PK.autoUpdate: true,
            PK.exportLocation: ("~/Desktop" as NSString).expandingTildeInPath,
            PK.startAtLogin: false,
            PK.hideIconsWhileCapturing: false,
            PK.copyBehaviour: 0,
            PK.afterScreenshot: [AfterAction.overlay.rawValue],
            PK.afterRecording: [AfterAction.overlay.rawValue],
            PK.ignoreAfterForDirectShortcuts: true,
            PK.windowBackground: 0,
            PK.windowPadding: 40.0,
            PK.plainColorHex: "#4A6CF7",
            PK.desktopCoverMode: 0,
            PK.desktopCoverColorHex: "#1E1E24",
            PK.screenshotFormat: "png",
            PK.jpegQuality: 0.9,
            PK.downscaleRetina: false,
            PK.add2xSuffix: false,
            PK.captureCursor: false,
            PK.freezeScreen: true,
            PK.crosshairMode: 2,
            PK.showMagnifier: false,
            PK.overlayDimOpacity: 0.2,
            PK.addBorder: false,
            PK.selfTimerInterval: 5,
            PK.windowShadow: true,
            PK.rememberLastArea: true,
            PK.ocrKeepLineBreaks: true,
            PK.ocrDetectLinks: true,
            PK.ocrLanguage: "auto",
            PK.pinRoundedCorners: true,
            PK.pinShadow: true,
            PK.pinBorder: false,
            PK.qaPosition: 0,
            PK.qaFollowCursor: true,
            PK.qaSize: 1.0,
            PK.qaAutoClose: false,
            PK.qaAutoCloseAction: 0,
            PK.qaAutoCloseInterval: 15,
            PK.qaCloseAfterDrag: true,
            PK.qaSaveAsk: false,
            PK.historyRetentionDays: 7,
            PK.fileNamePattern: "CodeShot {YYYY}-{MM}-{DD} at {hh}.{mm}.{ss}",
            PK.fileNameUTC: false,
            PK.fileNameRemoveIllegal: true,
            PK.fileNameCounter: 1,
            PK.askNameAfterCapture: false,
            PK.videoFPS: 30,
            PK.maxResolution: 0,
            PK.downscaleRetinaVideo: false,
            PK.recordSystemAudio: false,
            PK.recordMic: false,
            PK.micDeviceID: "",
            PK.recordMono: false,
            PK.showCountdown: true,
            PK.dimScreen: false,
            PK.showRecordingControls: true,
            PK.showTimeInMenuBar: true,
            PK.showCursorInVideo: true,
            PK.highlightClicks: false,
            PK.clickColorHex: "#FFC400",
            PK.clickStyle: 0,
            PK.clickSize: 44.0,
            PK.showKeystrokes: false,
            PK.keystrokesAllKeys: false,
            PK.keystrokesPosition: 4,
            PK.keystrokesDark: true,
            PK.doNotDisturb: false,
            PK.dndOnShortcut: "",
            PK.dndOffShortcut: "",
            PK.openEditorAfterRecording: false,
            PK.gifFPS: 15,
            PK.gifMaxWidth: 800,
            PK.gifQuality: 0.8,
            PK.annotateDrawShadow: true,
            PK.annotateInverseArrow: false,
            PK.annotateSmoothDrawing: true,
            PK.annotateAutoExpand: true,
            PK.annotateAlwaysOnTop: false,
            PK.annotateCloseAfterExport: true,
            PK.annotateLastColorHex: "#FF3B30",
            PK.annotateLastWidth: 4.0,
            PK.allowURLScheme: true,
            PK.onboardingDone: false,
        ])
    }

    static func bool(_ k: String) -> Bool { d.bool(forKey: k) }
    static func int(_ k: String) -> Int { d.integer(forKey: k) }
    static func double(_ k: String) -> Double { d.double(forKey: k) }
    static func string(_ k: String) -> String { d.string(forKey: k) ?? "" }
    static func set(_ v: Any?, _ k: String) { d.set(v, forKey: k) }

    static var exportURL: URL {
        let p = (string(PK.exportLocation) as NSString).expandingTildeInPath
        return URL(fileURLWithPath: p, isDirectory: true)
    }

    static func rect(_ k: String) -> CGRect? {
        guard let s = d.string(forKey: k), !s.isEmpty else { return nil }
        let r = NSRectFromString(s)
        return r.width > 2 && r.height > 2 ? r : nil
    }
    static func setRect(_ r: CGRect?, _ k: String) {
        d.set(r.map { NSStringFromRect($0) }, forKey: k)
    }

    static func actions(_ k: String) -> Set<AfterAction> {
        Set((d.stringArray(forKey: k) ?? []).compactMap(AfterAction.init(rawValue:)))
    }
    static func setActions(_ s: Set<AfterAction>, _ k: String) {
        d.set(s.map(\.rawValue).sorted(), forKey: k)
    }
}

/// Ações automáticas após captura (matriz "After capture").
enum AfterAction: String, CaseIterable, Identifiable {
    case overlay, copy, save, annotate, pin
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overlay: return "Mostrar Acesso Rápido"
        case .copy: return "Copiar para a área de transferência"
        case .save: return "Salvar no local de exportação"
        case .annotate: return "Abrir no editor (Anotar)"
        case .pin: return "Fixar na tela"
        }
    }
    var symbol: String {
        switch self {
        case .overlay: return "rectangle.on.rectangle"
        case .copy: return "doc.on.clipboard"
        case .save: return "square.and.arrow.down"
        case .annotate: return "pencil.and.outline"
        case .pin: return "pin"
        }
    }
    /// Ações que fazem sentido para vídeo.
    var appliesToRecording: Bool { self != .annotate && self != .pin }
}
