import AppKit
import SwiftUI
import AVFoundation
import Vision

@MainActor
enum SettingsWindowController {
    private static var window: NSWindow?
    static func show(page: SettingsPage? = nil) {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView())
            let w = NSWindow(contentViewController: host)
            w.title = "Ajustes do CodeShot"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 820, height: 560)
            w.setContentSize(NSSize(width: 880, height: 640))
            w.setFrameAutosaveName("CodeShotSettings")
            window = w
            w.center()
        }
        if let page { SettingsRouter.shared.page = page }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, screenshots, wallpaper, quickAccess, recording, annotate, shortcuts, advanced, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "Geral"
        case .screenshots: return "Capturas"
        case .wallpaper: return "Fundo da janela"
        case .quickAccess: return "Acesso Rápido"
        case .recording: return "Gravação"
        case .annotate: return "Editor"
        case .shortcuts: return "Atalhos"
        case .advanced: return "Avançado"
        case .about: return "Sobre"
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "Inicialização, sons, destino dos arquivos e o que acontece após cada captura."
        case .screenshots: return "Formato do arquivo, seleção de área, timer e capturas fixadas."
        case .wallpaper: return "Fundo usado em capturas de janela e ao ocultar os ícones da mesa."
        case .quickAccess: return "Miniatura flutuante que aparece depois de cada captura."
        case .recording: return "Vídeo, áudio, cliques, teclas e exportação de GIF."
        case .annotate: return "Comportamento das ferramentas e da janela de anotação."
        case .shortcuts: return "Atalhos globais para cada modo de captura."
        case .advanced: return "Nome dos arquivos, histórico, OCR e automação."
        case .about: return ""
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .screenshots: return "camera.viewfinder"
        case .wallpaper: return "photo.fill"
        case .quickAccess: return "rectangle.stack.fill"
        case .recording: return "record.circle.fill"
        case .annotate: return "pencil.tip.crop.circle.fill"
        case .shortcuts: return "command"
        case .advanced: return "slider.horizontal.3"
        case .about: return "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .general: return .gray
        case .screenshots: return .blue
        case .wallpaper: return .teal
        case .quickAccess: return .indigo
        case .recording: return .red
        case .annotate: return .orange
        case .shortcuts: return .purple
        case .advanced: return Color(nsColor: .darkGray)
        case .about: return .cyan
        }
    }

    static let sections: [[SettingsPage]] = [
        [.general, .screenshots, .wallpaper, .quickAccess],
        [.recording, .annotate],
        [.shortcuts, .advanced],
        [.about],
    ]
}

final class SettingsRouter: ObservableObject {
    @MainActor static let shared = SettingsRouter()
    @Published var page: SettingsPage = .general
}

private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct SettingsIcon: View {
    let page: SettingsPage
    var size: CGFloat = 22
    var body: some View {
        Image(systemName: page.symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .fill(LinearGradient(colors: [page.tint.opacity(0.85), page.tint], startPoint: .top, endPoint: .bottom))
            )
            .shadow(color: .black.opacity(0.12), radius: 0.5, y: 0.5)
    }
}

private struct SidebarRow: View {
    let page: SettingsPage
    let selected: Bool
    let action: () -> Void
    @Local private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                SettingsIcon(page: page)
                Text(page.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.white : Color.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Color.accentColor : Color.primary.opacity(hover ? 0.06 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct SettingsView: View {
    @ObservedObject private var router = SettingsRouter.shared

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detail
        }
        .frame(minWidth: 820, minHeight: 560)
        .ignoresSafeArea(.container, edges: .top)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("CodeShot").font(.system(size: 14, weight: .bold))
                    Text("Ajustes").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 46)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(SettingsPage.sections.indices, id: \.self) { i in
                        if i > 0 { Spacer().frame(height: 12) }
                        ForEach(SettingsPage.sections[i]) { p in
                            SidebarRow(page: p, selected: router.page == p) { router.page = p }
                        }
                    }
                }
                .padding(.horizontal, 10)
            }
        }
        .frame(width: 220)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(SidebarMaterial())
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            if router.page != .about {
                HStack(spacing: 12) {
                    SettingsIcon(page: router.page, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(router.page.title).font(.system(size: 20, weight: .bold))
                        Text(router.page.subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 40)
                .padding(.bottom, 4)
            }
            Group {
                switch router.page {
                case .general: GeneralSettings()
                case .screenshots: ScreenshotSettings()
                case .wallpaper: WallpaperSettings()
                case .quickAccess: QuickAccessSettings()
                case .recording: RecordingSettings()
                case .annotate: AnnotateSettings()
                case .shortcuts: ShortcutSettings()
                case .advanced: AdvancedSettings()
                case .about: AboutSettings()
                }
            }
            .scrollContentBackground(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Texto de rodapé de seção.
struct Footnote: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.system(size: 11)).foregroundStyle(.secondary) }
}

// MARK: - Geral

struct GeneralSettings: View {
    @AppStorage(PK.startAtLogin) var startAtLogin = false
    @AppStorage(PK.playSounds) var playSounds = true
    @AppStorage(PK.hideIconsWhileCapturing) var hideIcons = false
    @AppStorage(PK.exportLocation) var exportLocation = ""
    @AppStorage(PK.autoUpdate) var autoUpdate = true

    var body: some View {
        Form {
            Section("Atualizações") {
                Toggle("Procurar atualizações automaticamente", isOn: $autoUpdate)
                LabeledContent("Versão \(Updater.shared.currentVersion)") {
                    Button("Procurar agora") { Task { await Updater.shared.check(userInitiated: true) } }
                }
            }
            Section("Comportamento") {
                Toggle("Iniciar ao fazer login", isOn: $startAtLogin)
                    .onChange(of: startAtLogin) { _, v in LoginItem.set(v) }
                Toggle("Tocar sons (obturador, gravação)", isOn: $playSounds)
                Toggle("Ocultar ícones da mesa durante a captura", isOn: $hideIcons)
            }
            Section("Local de exportação") {
                HStack {
                    Text(exportLocation).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Spacer()
                    Button("Escolher…") {
                        if let u = FilePrompts.chooseFolder(start: Prefs.exportURL) { exportLocation = u.path }
                    }
                }
            }
            Section {
                AfterCaptureMatrix()
            } header: { Text("Após a captura") } footer: {
                Footnote("As ações rodam em ordem: salvar → copiar → abrir (Acesso Rápido, editor, fixar).")
            }
            Section("Permissões") { PermissionsView() }
        }
        .formStyle(.grouped)
    }
}

struct AfterCaptureMatrix: View {
    @Local private var shot = Prefs.actions(PK.afterScreenshot)
    @Local private var rec = Prefs.actions(PK.afterRecording)

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
            GridRow {
                Text("Ação").font(.caption).foregroundStyle(.secondary)
                Text("Captura").font(.caption).foregroundStyle(.secondary)
                Text("Gravação").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(AfterAction.allCases) { a in
                GridRow {
                    Label(a.title, systemImage: a.symbol)
                    Toggle("", isOn: bind(a, in: $shot, key: PK.afterScreenshot)).labelsHidden()
                    if a.appliesToRecording {
                        Toggle("", isOn: bind(a, in: $rec, key: PK.afterRecording)).labelsHidden()
                    } else {
                        Text("—").foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private func bind(_ a: AfterAction, in set: Binding<Set<AfterAction>>, key: String) -> Binding<Bool> {
        Binding(get: { set.wrappedValue.contains(a) }, set: { on in
            if on { set.wrappedValue.insert(a) } else { set.wrappedValue.remove(a) }
            Prefs.setActions(set.wrappedValue, key)
        })
    }
}

// MARK: - Papel de parede

struct WallpaperSettings: View {
    @AppStorage(PK.windowBackground) var windowBackground = 0
    @AppStorage(PK.windowPadding) var padding = 40.0
    @AppStorage(PK.plainColorHex) var plainHex = "#4A6CF7"
    @AppStorage(PK.windowShadow) var shadow = true
    @AppStorage(PK.desktopCoverMode) var coverMode = 0
    @AppStorage(PK.desktopCoverColorHex) var coverHex = "#1E1E24"

    var body: some View {
        Form {
            Section {
                Picker("Fundo", selection: $windowBackground) {
                    Text("Papel de parede").tag(0)
                    Text("Transparente").tag(1)
                    Text("Cor sólida").tag(2)
                }.pickerStyle(.segmented)
                if windowBackground == 2 { HexColorPicker(title: "Cor", hex: $plainHex) }
                if windowBackground != 1 {
                    Slider(value: $padding, in: 0...160, step: 4) { Text("Margem: \(Int(padding)) pt") }
                }
                Toggle("Capturar sombra da janela", isOn: $shadow)
            } header: { Text("Capturas de janela") } footer: {
                Footnote("Segure ⇧ ao clicar para alternar transparente ⇄ papel de parede. Segure ⌥ para remover a sombra.")
            }
            Section("Ao ocultar ícones do desktop") {
                Picker("Mostrar", selection: $coverMode) {
                    Text("Papel de parede atual").tag(0)
                    Text("Cor sólida").tag(1)
                }.pickerStyle(.segmented)
                if coverMode == 1 { HexColorPicker(title: "Cor", hex: $coverHex) }
            }
        }.formStyle(.grouped)
    }
}

// MARK: - Atalhos

struct ShortcutSettings: View {
    @AppStorage(PK.ignoreAfterForDirectShortcuts) var ignoreAfter = true
    @Local private var refresh = 0

    var body: some View {
        Form {
            Section {
                ForEach(AppAction.allCases) { a in
                    HStack {
                        Image(systemName: a.symbol).foregroundStyle(.secondary).frame(width: 20)
                        Text(a.title)
                        Spacer()
                        ShortcutRecorder(action: a, refresh: $refresh)
                    }
                }
            }
            Section {
                Toggle("Atalhos com parâmetros diretos (URL) ignoram ações \"Após a captura\"", isOn: $ignoreAfter)
                Button("Restaurar atalhos padrão") { HotKeyManager.shared.resetAll(); refresh += 1 }
            } footer: {
                Footnote("Para usar ⇧⌘3/4/5, desative-os primeiro em Ajustes do Sistema › Teclado › Atalhos › Capturas de Tela.")
            }
        }.formStyle(.grouped).id(refresh)
    }
}

struct ShortcutRecorder: View {
    let action: AppAction
    @Binding var refresh: Int
    @Local private var recording = false
    @Local private var monitor: Any? = nil
    @Local private var warning: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let warning { Text(warning).font(.caption).foregroundStyle(.orange) }
            else if !recording && HotKeyManager.shared.failed.contains(action) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .help("Este atalho está em uso por outro app (ou pelo macOS) e não foi ativado. Escolha outro.")
            }
            Button(recording ? "Pressione o atalho…" : (HotKeyManager.shared.combo(for: action)?.display ?? "Gravar atalho")) {
                recording ? stop() : start()
            }
            .frame(width: 150)
            Button { HotKeyManager.shared.setCombo(nil, for: action); refresh += 1 } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless).help("Remover atalho")
                .opacity(HotKeyManager.shared.combo(for: action) != nil && !recording ? 1 : 0)
                .disabled(HotKeyManager.shared.combo(for: action) == nil || recording)
        }
    }

    private func start() {
        recording = true
        warning = nil
        HotKeyManager.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil } // Esc
            let flags = e.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !flags.isEmpty else { NSSound.beep(); return nil }
            let carbon = KeyCombo.carbonFlags(from: flags)
            let combo = KeyCombo(keyCode: UInt32(e.keyCode), carbonModifiers: carbon,
                                 display: KeyCombo.symbols(carbon: carbon) + KeyCombo.keyName(for: e))
            if let other = HotKeyManager.shared.conflict(combo, excluding: action) {
                warning = "Em uso por \(other.title)"
                NSSound.beep()
                return nil
            }
            stop()
            HotKeyManager.shared.setCombo(combo, for: action)
            refresh += 1
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        HotKeyManager.shared.resume()
    }
}

// MARK: - Acesso rápido

struct QuickAccessSettings: View {
    @AppStorage(PK.qaPosition) var position = 0
    @AppStorage(PK.qaFollowCursor) var follow = true
    @AppStorage(PK.qaSize) var size = 1.0
    @AppStorage(PK.qaAutoClose) var autoClose = false
    @AppStorage(PK.qaAutoCloseAction) var autoCloseAction = 0
    @AppStorage(PK.qaAutoCloseInterval) var interval = 15
    @AppStorage(PK.qaCloseAfterDrag) var closeAfterDrag = true
    @AppStorage(PK.qaSaveAsk) var saveAsk = false

    var body: some View {
        Form {
            Section("Posição") {
                Picker("Lado da tela", selection: $position) { Text("Esquerda").tag(0); Text("Direita").tag(1) }
                    .pickerStyle(.segmented)
                Toggle("Multi-monitor: mostrar na tela do cursor", isOn: $follow)
                Slider(value: $size, in: 0.7...1.6) { Text("Tamanho") }
            }
            Section {
                Toggle("Ativar", isOn: $autoClose)
                Picker("Ação", selection: $autoCloseAction) { Text("Fechar").tag(0); Text("Salvar e fechar").tag(1) }
                    .disabled(!autoClose)
                Picker("Intervalo", selection: $interval) {
                    ForEach([5, 10, 15, 30, 60, 120, 300, 600], id: \.self) { s in
                        Text(s < 60 ? "\(s) segundos" : "\(s / 60) minuto\(s >= 120 ? "s" : "")").tag(s)
                    }
                }.disabled(!autoClose)
            } header: { Text("Fechamento automático") } footer: {
                Footnote("O timer pausa enquanto o mouse está sobre a miniatura.")
            }
            Section("Arrastar e soltar / Salvar") {
                Toggle("Fechar após arrastar", isOn: $closeAfterDrag)
                Picker("Botão Salvar", selection: $saveAsk) {
                    Text("Salvar no local de exportação").tag(false)
                    Text("Perguntar destino").tag(true)
                }
            }
        }.formStyle(.grouped)
    }
}

// MARK: - Gravação

struct RecordingSettings: View {
    @AppStorage(PK.videoFPS) var fps = 30
    @AppStorage(PK.maxResolution) var maxRes = 0
    @AppStorage(PK.downscaleRetinaVideo) var downscale = false
    @AppStorage(PK.recordSystemAudio) var systemAudio = false
    @AppStorage(PK.recordMic) var mic = false
    @AppStorage(PK.micDeviceID) var micID = ""
    @AppStorage(PK.recordMono) var mono = false
    @AppStorage(PK.showCountdown) var countdown = true
    @AppStorage(PK.dimScreen) var dim = false
    @AppStorage(PK.showRecordingControls) var controls = true
    @AppStorage(PK.showTimeInMenuBar) var timeInMenuBar = true
    @AppStorage(PK.showCursorInVideo) var cursor = true
    @AppStorage(PK.highlightClicks) var clicks = false
    @AppStorage(PK.clickColorHex) var clickHex = "#FFC400"
    @AppStorage(PK.clickStyle) var clickStyle = 0
    @AppStorage(PK.clickSize) var clickSize = 44.0
    @AppStorage(PK.showKeystrokes) var keys = false
    @AppStorage(PK.keystrokesAllKeys) var allKeys = false
    @AppStorage(PK.keystrokesPosition) var keysPos = 4
    @AppStorage(PK.keystrokesDark) var keysDark = true
    @AppStorage(PK.doNotDisturb) var dnd = false
    @AppStorage(PK.dndOnShortcut) var dndOn = ""
    @AppStorage(PK.dndOffShortcut) var dndOff = ""
    @AppStorage(PK.openEditorAfterRecording) var openEditor = false
    @AppStorage(PK.gifFPS) var gifFPS = 15
    @AppStorage(PK.gifMaxWidth) var gifWidth = 800
    @AppStorage(PK.gifQuality) var gifQuality = 0.8

    var body: some View {
        Form {
            Section("Vídeo") {
                Picker("FPS", selection: $fps) { ForEach([15, 24, 30, 60], id: \.self) { Text("\($0) fps").tag($0) } }
                Picker("Resolução máxima", selection: $maxRes) {
                    Text("Original").tag(0); Text("1440p").tag(1440); Text("1080p").tag(1080); Text("720p").tag(720); Text("480p").tag(480)
                }
                Toggle("Escalar vídeos Retina para 1x", isOn: $downscale)
                Toggle("Abrir editor de vídeo após gravar", isOn: $openEditor)
            }
            Section {
                Toggle("Gravar áudio do sistema", isOn: $systemAudio)
                Toggle("Gravar microfone", isOn: $mic)
                if mic {
                    Picker("Microfone", selection: $micID) {
                        Text("Padrão do sistema").tag("")
                        ForEach(AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices, id: \.uniqueID) {
                            Text($0.localizedName).tag($0.uniqueID)
                        }
                    }
                }
                Toggle("Gravar em mono", isOn: $mono)
            } header: { Text("Áudio") } footer: {
                Footnote("Sistema e microfone ficam em faixas separadas no MP4.")
            }
            Section("Durante a gravação") {
                Toggle("Contagem regressiva (3 s)", isOn: $countdown)
                Toggle("Escurecer fora da área gravada", isOn: $dim)
                Toggle("Mostrar controles flutuantes", isOn: $controls)
                Toggle("Mostrar tempo na barra de menus", isOn: $timeInMenuBar)
                Toggle("Mostrar cursor", isOn: $cursor)
            }
            Section("Destaque de cliques") {
                Toggle("Destacar cliques do mouse", isOn: $clicks)
                if clicks {
                    Picker("Estilo", selection: $clickStyle) { Text("Contorno").tag(0); Text("Preenchido").tag(1) }.pickerStyle(.segmented)
                    HexColorPicker(title: "Cor", hex: $clickHex)
                    Slider(value: $clickSize, in: 24...96) { Text("Tamanho") }
                }
            }
            Section("Teclas pressionadas") {
                Toggle("Mostrar teclas pressionadas", isOn: $keys)
                if keys {
                    Picker("Teclas", selection: $allKeys) { Text("Só com modificadores (⌘⌥⌃)").tag(false); Text("Todas").tag(true) }
                    Picker("Posição", selection: $keysPos) {
                        Text("Sup. esquerda").tag(0); Text("Sup. centro").tag(1); Text("Sup. direita").tag(2)
                        Text("Inf. esquerda").tag(3); Text("Inf. centro").tag(4); Text("Inf. direita").tag(5)
                    }
                    Picker("Aparência", selection: $keysDark) { Text("Escura").tag(true); Text("Clara").tag(false) }.pickerStyle(.segmented)
                    Text("Teclas digitadas em campos de senha não são capturadas pelo macOS.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Não Perturbe") {
                Toggle("Ativar Foco durante a gravação", isOn: $dnd)
                if dnd {
                    TextField("Atalho (app Atalhos) para ativar", text: $dndOn)
                    TextField("Atalho (app Atalhos) para desativar", text: $dndOff)
                    Text("O macOS não expõe API pública de Foco. Crie dois atalhos no app Atalhos com a ação \"Definir Foco\" e informe os nomes.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Stepper("FPS: \(gifFPS)", value: $gifFPS, in: 5...30)
                Picker("Largura máxima", selection: $gifWidth) {
                    Text("Original").tag(0)
                    ForEach([1200, 960, 800, 640, 480, 320], id: \.self) { Text("\($0) px").tag($0) }
                }
                Slider(value: $gifQuality, in: 0.3...1.0) { Text("Qualidade") }
            } header: { Text("GIF") } footer: {
                Footnote("Qualidade menor descarta mais quadros quase idênticos (arquivo menor).")
            }
        }.formStyle(.grouped)
    }
}

// MARK: - Capturas

struct ScreenshotSettings: View {
    @AppStorage(PK.screenshotFormat) var format = "png"
    @AppStorage(PK.jpegQuality) var quality = 0.9
    @AppStorage(PK.downscaleRetina) var downscale = false
    @AppStorage(PK.add2xSuffix) var suffix = false
    @AppStorage(PK.captureCursor) var cursor = false
    @AppStorage(PK.freezeScreen) var freeze = true
    @AppStorage(PK.crosshairMode) var crosshair = 2
    @AppStorage(PK.showMagnifier) var magnifier = false
    @AppStorage(PK.overlayDimOpacity) var dim = 0.2
    @AppStorage(PK.addBorder) var border = false
    @AppStorage(PK.selfTimerInterval) var timer = 5
    @AppStorage(PK.rememberLastArea) var remember = true
    @AppStorage(PK.pinRoundedCorners) var pinRounded = true
    @AppStorage(PK.pinShadow) var pinShadow = true
    @AppStorage(PK.pinBorder) var pinBorder = false

    var body: some View {
        Form {
            Section("Arquivo") {
                Picker("Formato", selection: $format) {
                    Text("PNG").tag("png"); Text("JPEG").tag("jpeg"); Text("HEIC").tag("heic"); Text("TIFF").tag("tiff")
                }
                if format == "jpeg" || format == "heic" { Slider(value: $quality, in: 0.4...1.0) { Text("Qualidade") } }
                Toggle("Escalar capturas Retina para 1x", isOn: $downscale)
                Toggle("Adicionar sufixo \"@2x\" em capturas Retina", isOn: $suffix).disabled(downscale)
                Toggle("Adicionar borda de 1 px", isOn: $border)
            }
            Section("Seleção") {
                Picker("Guias (linhas em cruz)", selection: $crosshair) {
                    Text("Sempre").tag(0); Text("Ao segurar ⌘").tag(1); Text("Desativadas").tag(2)
                }
                Toggle("Mostrar lupa de pixels", isOn: $magnifier)
                LabeledContent("Escurecimento fora da seleção") {
                    HStack {
                        Slider(value: $dim, in: 0...0.6).frame(width: 160)
                        Text("\(Int((dim * 100).rounded()))%").monospacedDigit().frame(width: 36, alignment: .trailing)
                    }
                }
                Toggle("Congelar a tela durante a seleção", isOn: $freeze)
                Toggle("All-In-One lembra a última seleção", isOn: $remember)
                Toggle("Incluir cursor nas capturas", isOn: $cursor)
            }
            Section("Self-Timer") {
                Picker("Intervalo", selection: $timer) { ForEach([2, 5, 10, 15], id: \.self) { Text("\($0) segundos").tag($0) } }
            }
            Section("Capturas fixadas (Pin)") {
                Toggle("Cantos arredondados", isOn: $pinRounded)
                Toggle("Sombra", isOn: $pinShadow)
                Toggle("Borda", isOn: $pinBorder)
            }
        }.formStyle(.grouped)
    }
}

// MARK: - Anotar

struct AnnotateSettings: View {
    @AppStorage(PK.annotateDrawShadow) var shadow = true
    @AppStorage(PK.annotateInverseArrow) var inverse = false
    @AppStorage(PK.annotateSmoothDrawing) var smooth = true
    @AppStorage(PK.annotateAutoExpand) var expand = true
    @AppStorage(PK.annotateAlwaysOnTop) var onTop = false
    @AppStorage(PK.annotateCloseAfterExport) var closeAfter = true

    var body: some View {
        Form {
            Section("Ferramentas") {
                Toggle("Sombra nos objetos", isOn: $shadow)
                Toggle("Inverter direção da seta", isOn: $inverse)
                Toggle("Suavizar desenho livre", isOn: $smooth)
            }
            Section("Canvas e janela") {
                Toggle("Expandir canvas automaticamente", isOn: $expand)
                Toggle("Janela sempre no topo", isOn: $onTop)
                Toggle("Fechar o editor após copiar (⌘C) ou salvar (⌘S)", isOn: $closeAfter)
            }
            Section("Atalhos de ferramenta") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                    ForEach(ToolKind.allCases) { t in
                        HStack(spacing: 8) {
                            Text(t.key)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .frame(width: 22, height: 20)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
                            Image(systemName: t.symbol).foregroundStyle(.secondary).frame(width: 18)
                            Text(t.title).font(.system(size: 12))
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }.formStyle(.grouped)
    }
}

// MARK: - Avançado

struct AdvancedSettings: View {
    @AppStorage(PK.fileNamePattern) var pattern = ""
    @AppStorage(PK.fileNameUTC) var utc = false
    @AppStorage(PK.fileNameRemoveIllegal) var removeIllegal = true
    @AppStorage(PK.fileNameCounter) var counter = 1
    @AppStorage(PK.askNameAfterCapture) var askName = false
    @AppStorage(PK.historyRetentionDays) var retention = 7
    @AppStorage(PK.copyBehaviour) var copyBehaviour = 0
    @AppStorage(PK.ocrKeepLineBreaks) var lineBreaks = true
    @AppStorage(PK.ocrDetectLinks) var detectLinks = true
    @AppStorage(PK.ocrLanguage) var ocrLang = "auto"
    @AppStorage(PK.allowURLScheme) var allowURL = true

    private var languages: [String] {
        (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? ["en-US", "pt-BR"]
    }

    var body: some View {
        Form {
            Section("Nome do arquivo") {
                TextField("Padrão", text: $pattern)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(FileNaming.tokens) { t in
                            Button(t.title) { pattern += t.id }.controlSize(.small)
                        }
                    }
                }
                Text("Prévia: \(FileNaming.make(pattern: pattern, consumeCounter: false)).png")
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                Toggle("Usar fuso UTC", isOn: $utc)
                Toggle("Remover caracteres ilegais", isOn: $removeIllegal)
                Stepper("Próximo número {n}: \(counter)", value: $counter, in: 1...999_999)
                Toggle("Perguntar nome após cada captura", isOn: $askName)
            }
            Section {
                Picker("Manter histórico", selection: $retention) {
                    Text("1 dia").tag(1); Text("3 dias").tag(3); Text("1 semana").tag(7); Text("1 mês").tag(30); Text("Não guardar").tag(0)
                }
            } header: { Text("Histórico") } footer: {
                Footnote("Restaure arquivos antigos em \"Histórico de Capturas\" no menu.")
            }
            Section("Área de transferência") {
                Picker("Copiar", selection: $copyBehaviour) {
                    Text("Arquivo e imagem (padrão)").tag(0); Text("Só imagem").tag(1); Text("Só arquivo").tag(2)
                }
            }
            Section("Reconhecimento de texto (OCR)") {
                Picker("Idioma", selection: $ocrLang) {
                    Text("Detectar automaticamente").tag("auto")
                    ForEach(languages, id: \.self) { Text($0).tag($0) }
                }
                Toggle("Manter quebras de linha", isOn: $lineBreaks)
                Toggle("Detectar links", isOn: $detectLinks)
            }
            Section("Automação") {
                Toggle("Permitir que apps controlem o CodeShot (URL scheme codeshot://)", isOn: $allowURL)
                Text("Ex.: open \"codeshot://capture-area?x=0&y=0&width=800&height=600\"")
                    .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }.formStyle(.grouped)
    }
}

struct AboutSettings: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            Text("CodeShot").font(.system(size: 30, weight: .bold))
            Text("Versão \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")")
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 3)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
            Text("Captura, gravação e anotação de tela.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Procurar atualizações") { Task { await Updater.shared.check(userInitiated: true) } }
                Button("Permissões…") { PermissionsWindowController.show() }
                Button("Histórico de capturas") { HistoryWindowController.show() }
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
