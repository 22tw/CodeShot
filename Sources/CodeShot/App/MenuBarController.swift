import AppKit
import SwiftUI

/// Ícone da barra superior. Abre um painel desenhado (o mesmo do Windows) no lugar do menu nativo.
@MainActor
final class MenuBarController: NSObject {
    static let shared = MenuBarController()

    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private let model = MenuPanelModel()

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = MenuBarGlyph.image
        item.button?.imagePosition = .imageLeading
        item.button?.target = self
        item.button?.action = #selector(toggle(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item

        popover.behavior = .transient
        popover.animates = false
        let host = NSHostingController(rootView: MenuPanelView(model: model) { [weak self] cmd in self?.run(cmd) })
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        rebuildMenu()
    }

    /// Atualiza estado e atalhos mostrados (chamado quando algo muda).
    func rebuildMenu() { model.refresh() }

    @objc private func toggle(_ sender: NSStatusBarButton) {
        if popover.isShown { popover.performClose(nil); return }
        model.refresh()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func run(_ cmd: MenuCommand) {
        popover.performClose(nil)
        // Deixa o painel fechar antes de mostrar overlays.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            MainActor.assumeIsolated {
                switch cmd {
                case .action(let a): AppCoordinator.perform(a)
                case .stopRecording: RecordingCoordinator.shared.stop()
                case .unlockPins: PinWindowController.unlockAll()
                case .settings: SettingsWindowController.show()
                case .permissions: PermissionsWindowController.show()
                case .updates: Task { await Updater.shared.check(userInitiated: true) }
                case .quit: NSApp.terminate(nil)
                }
            }
        }
    }

    @objc func openSettings() { SettingsWindowController.show() }

    /// Exibe o tempo de gravação ao lado do ícone (ou volta ao normal com `nil`).
    func setRecording(elapsed: String?) {
        guard let button = statusItem?.button else { return }
        if let elapsed {
            button.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Gravando")
            button.contentTintColor = .systemRed
            button.title = Prefs.bool(PK.showTimeInMenuBar) ? " \(elapsed)" : ""
        } else {
            button.image = MenuBarGlyph.image
            button.contentTintColor = nil
            button.title = ""
        }
        model.refresh()
    }
}

// MARK: - Painel

enum MenuCommand {
    case action(AppAction)
    case stopRecording, unlockPins, settings, permissions, updates, quit
}

@MainActor
final class MenuPanelModel: ObservableObject {
    @Published var recording = false
    @Published var desktopHidden = false
    @Published var lockedPins = false
    @Published var version = ""
    /// Muda a cada `refresh` para reler os atalhos.
    @Published var tick = 0

    func refresh() {
        recording = RecordingCoordinator.shared.isRecording
        desktopHidden = DesktopIconsController.shared.isHidden
        lockedPins = PinWindowController.hasLocked
        version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        tick += 1
    }
}

private struct Entry: Identifiable {
    let action: AppAction
    let label: String
    let symbol: String
    var tint: Color? = nil
    var id: String { action.rawValue }
}

private func hex(_ s: String) -> Color { Color(nsColor: NSColor(hex: s) ?? .controlAccentColor) }

private let captureEntries: [Entry] = [
    Entry(action: .captureArea, label: "Área", symbol: "rectangle.dashed", tint: hex("#4f5bf5")),
    Entry(action: .capturePreviousArea, label: "Área anterior", symbol: "arrow.counterclockwise", tint: hex("#7c5cf2")),
    Entry(action: .captureFullscreen, label: "Tela cheia", symbol: "display", tint: hex("#0ea5e9")),
    Entry(action: .captureWindow, label: "Janela", symbol: "macwindow", tint: hex("#14b8a6")),
    Entry(action: .selfTimer, label: "Com timer", symbol: "timer", tint: hex("#f59e0b")),
    Entry(action: .scrollingCapture, label: "Com rolagem", symbol: "scroll", tint: hex("#22c55e")),
    Entry(action: .captureText, label: "Texto (OCR)", symbol: "text.viewfinder", tint: hex("#ec4899")),
]

private let copyEntries: [Entry] = [
    Entry(action: .copyArea, label: "Área", symbol: "rectangle.dashed"),
    Entry(action: .copyWindow, label: "Janela", symbol: "macwindow"),
    Entry(action: .copyFullscreen, label: "Tela cheia", symbol: "display"),
]

private let openEntries: [Entry] = [
    Entry(action: .openAnnotate, label: "Editor", symbol: "photo.badge.plus"),
    Entry(action: .openFromClipboard, label: "Da área de transf.", symbol: "doc.on.clipboard"),
    Entry(action: .pinToScreen, label: "Fixar", symbol: "pin"),
]

private let red = Color(red: 0.91, green: 0.22, blue: 0.24)

@MainActor
struct MenuPanelView: View {
    @ObservedObject var model: MenuPanelModel
    let run: (MenuCommand) -> Void

    var body: some View {
        let _ = model.tick
        VStack(alignment: .leading, spacing: 1) {
            header
            hero
            label("Capturar")
            ForEach(captureEntries) { e in row(e.label, e.symbol, tint: e.tint, keys: combo(e.action)) { run(.action(e.action)) } }
            label("Copiar direto")
            tiles(copyEntries, prefix: "Copiar")
            label("Gravar")
            recording
            label("Abrir")
            tiles(openEntries, prefix: "Abrir")
            separator
            row("Histórico de capturas", "clock.arrow.circlepath", keys: combo(.history)) { run(.action(.history)) }
            row("Restaurar fechada recentemente", "arrow.uturn.backward.circle", keys: combo(.restoreRecentlyClosed)) { run(.action(.restoreRecentlyClosed)) }
            row(model.desktopHidden ? "Mostrar ícones da mesa" : "Ocultar ícones da mesa", "eye.slash", keys: combo(.toggleDesktopIcons)) { run(.action(.toggleDesktopIcons)) }
            if model.lockedPins {
                row("Destravar capturas fixadas", "lock.open") { run(.unlockPins) }
            }
            separator
            footer
        }
        .padding(8)
        .frame(width: 300)
    }

    // MARK: partes

    private var header: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 22, height: 22)
            Text("CodeShot").font(.system(size: 13.5, weight: .semibold))
            Spacer()
            if !model.version.isEmpty {
                Text("v\(model.version)").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 6).padding(.top, 2).padding(.bottom, 8)
    }

    private var hero: some View {
        PanelButton(action: { run(.action(.allInOne)) }) { hover in
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.2)))
                VStack(alignment: .leading, spacing: 1) {
                    Text("All-In-One").font(.system(size: 13.5, weight: .semibold))
                    Text("Selecione e escolha o que fazer").font(.system(size: 11)).opacity(0.85).lineLimit(1)
                }
                Spacer(minLength: 4)
                Keys(combo: combo(.allInOne), onAccent: true)
            }
            .foregroundStyle(.white)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: [hex("#5b5bf7"), hex("#14b8c4")], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .brightness(hover ? 0.05 : 0)
            )
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder private var recording: some View {
        if model.recording {
            PanelButton(action: { run(.stopRecording) }) { hover in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) { PulseDot(); Text("Parar gravação").fontWeight(.semibold) }
                    Text("Para e salva o que foi gravado").font(.system(size: 11)).opacity(0.85)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(red).brightness(hover ? 0.06 : 0))
            }
            .padding(.horizontal, 2)
        } else {
            HStack(spacing: 6) {
                recTile(.recordScreen, "Vídeo", "video.fill")
                recTile(.recordGIF, "GIF", "photo.stack")
            }
            .padding(.horizontal, 2)
        }
    }

    private func recTile(_ a: AppAction, _ title: String, _ symbol: String) -> some View {
        PanelButton(action: { run(.action(a)) }) { hover in
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 22, height: 22).background(Circle().fill(red))
                    Text(title).fontWeight(.semibold)
                }
                Keys(combo: combo(a)).frame(height: 18)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .background(tileBackground(hover: hover, tint: red))
        }
    }

    private func tiles(_ entries: [Entry], prefix: String) -> some View {
        HStack(spacing: 6) {
            ForEach(entries) { e in
                PanelButton(action: { run(.action(e.action)) }) { hover in
                    VStack(spacing: 4) {
                        Image(systemName: e.symbol).font(.system(size: 15, weight: .medium))
                        Text(e.label).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(hover ? Color.accentColor : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(tileBackground(hover: hover, tint: .accentColor))
                }
                .help(combo(e.action).map { "\(prefix) \(e.label.lowercased()) (\($0.display))" } ?? "\(prefix) \(e.label.lowercased())")
            }
        }
        .padding(.horizontal, 2)
    }

    private func tileBackground(hover: Bool, tint: Color) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(hover ? tint.opacity(0.13) : Color.primary.opacity(0.045))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    private func row(_ title: String, _ symbol: String, tint: Color? = nil, keys: KeyCombo? = nil, action: @escaping () -> Void) -> some View {
        PanelButton(action: action) { hover in
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(tint ?? .secondary)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill((tint ?? .primary).opacity(tint == nil ? 0.07 : 0.15)))
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                Keys(combo: keys)
            }
            .padding(.horizontal, 6)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(hover ? 0.08 : 0)))
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            footButton("Ajustes", "gearshape") { run(.settings) }
            footButton("Permissões", "lock.shield") { run(.permissions) }
            footButton("Atualizar", "arrow.triangle.2.circlepath") { run(.updates) }
            footButton("Sair", "power", danger: true) { run(.quit) }
        }
    }

    private func footButton(_ title: String, _ symbol: String, danger: Bool = false, action: @escaping () -> Void) -> some View {
        PanelButton(action: action) { hover in
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                Text(title).font(.system(size: 10.5))
            }
            .foregroundStyle(hover ? (danger ? red : Color.primary) : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hover ? (danger ? red.opacity(0.14) : Color.primary.opacity(0.08)) : .clear))
        }
    }

    private func label(_ t: String) -> some View {
        Text(t).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 4)
    }

    private var separator: some View {
        Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 1).padding(.horizontal, 6).padding(.vertical, 6)
    }

    private func combo(_ a: AppAction) -> KeyCombo? { HotKeyManager.shared.combo(for: a) }
}

/// Botão sem estilo que informa o hover ao conteúdo.
private struct PanelButton<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: (Bool) -> Content
    @State private var hover = false

    var body: some View {
        Button(action: action) { content(hover).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.1), value: hover)
    }
}

/// Atalho em teclas separadas: ⇧ ⌘ 2.
private struct Keys: View {
    let combo: KeyCombo?
    var onAccent = false

    var body: some View {
        if let c = combo {
            let mods = c.display.prefix(while: { "⌃⌥⇧⌘".contains($0) }).map { String($0) }
            HStack(spacing: 3) {
                ForEach(Array((mods + [c.keyOnly]).enumerated()), id: \.offset) { _, k in
                    Text(k)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(onAccent ? Color.white : Color.secondary)
                        .frame(minWidth: 18, minHeight: 18)
                        .padding(.horizontal, k.count > 1 ? 4 : 0)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(onAccent ? Color.white.opacity(0.2) : Color.primary.opacity(0.06))
                                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(onAccent ? Color.clear : Color.primary.opacity(0.1)))
                        )
                }
            }
        }
    }
}

private struct PulseDot: View {
    @State private var dim = false
    var body: some View {
        Circle().fill(.white).frame(width: 10, height: 10)
            .opacity(dim ? 0.35 : 1)
            .onAppear { withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { dim = true } }
    }
}
