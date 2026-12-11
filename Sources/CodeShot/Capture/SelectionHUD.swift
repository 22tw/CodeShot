import AppKit
import AVFoundation
import SwiftUI

// Painéis flutuantes do seletor: All-In-One e preparação de gravação.

/// Fundo comum dos painéis (vidro escuro, cantos arredondados).
private struct HUDBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(white: 0.11).opacity(0.94))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1)))
            )
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
    }
}

/// Botão com ícone + rótulo curto.
private struct HUDButton: View {
    let symbol: String
    let title: String
    var help: String = ""
    var on = false
    var prominent = false
    let action: () -> Void
    @Local private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(height: 18)
                Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1)
            }
            .frame(minWidth: 54)
            .padding(.vertical, 6).padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(prominent ? Color.accentColor : (on ? Color.white.opacity(0.2) : (hover ? Color.white.opacity(0.1) : .clear)))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help.isEmpty ? title : help)
        .onHover { hover = $0 }
    }
}

private struct HUDDivider: View {
    var body: some View { Rectangle().fill(.white.opacity(0.14)).frame(width: 1, height: 34).padding(.horizontal, 2) }
}

// MARK: - All-In-One

struct AllInOneHUD: View {
    let act: (SelectionAction) -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            HUDButton(symbol: "camera.fill", title: "Capturar", help: "Capturar  ↩", prominent: true) { act(.capture) }
            HUDButton(symbol: "doc.on.clipboard", title: "Copiar") { act(.copy) }
            HUDButton(symbol: "pencil.and.outline", title: "Anotar") { act(.annotate) }
            HUDButton(symbol: "pin", title: "Fixar") { act(.pin) }
            HUDDivider()
            HUDButton(symbol: "text.viewfinder", title: "Texto", help: "Copiar texto (OCR)") { act(.ocr) }
            HUDButton(symbol: "timer", title: "Timer") { act(.timer) }
            HUDButton(symbol: "scroll", title: "Rolagem", help: "Captura com rolagem") { act(.scrolling) }
            HUDDivider()
            HUDButton(symbol: "record.circle", title: "Vídeo", help: "Preparar gravação de vídeo") { act(.video) }
            HUDButton(symbol: "photo.stack", title: "GIF", help: "Preparar gravação de GIF") { act(.gif) }
            HUDDivider()
            HUDButton(symbol: "xmark", title: "Cancelar", help: "Cancelar  esc") { cancel() }
        }
        .modifier(HUDBackground())
    }
}

// MARK: - Preparação da gravação

struct RecordingSetupHUD: View {
    let gif: Bool
    let size: String
    let setGIF: (Bool) -> Void
    let fullScreen: () -> Void
    let record: () -> Void
    let cancel: () -> Void

    @AppStorage(PK.recordMic) private var mic = false
    @AppStorage(PK.micDeviceID) private var micID = ""
    @AppStorage(PK.recordSystemAudio) private var systemAudio = false
    @AppStorage(PK.showCursorInVideo) private var cursor = true
    @AppStorage(PK.highlightClicks) private var clicks = false
    @AppStorage(PK.showKeystrokes) private var keys = false
    @AppStorage(PK.showCountdown) private var countdown = true

    var body: some View {
        HStack(spacing: 2) {
            // modo
            HStack(spacing: 0) {
                modeButton("Vídeo", "record.circle", selected: !gif) { setGIF(false) }
                modeButton("GIF", "photo.stack", selected: gif) { setGIF(true) }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.08)))
            HUDDivider()
            if !gif {
                micButton
                HUDButton(symbol: systemAudio ? "speaker.wave.2.fill" : "speaker.slash", title: "Som do Mac",
                          help: "Gravar o áudio do sistema", on: systemAudio) { systemAudio.toggle() }
            }
            HUDButton(symbol: "cursorarrow", title: "Cursor", help: "Mostrar o cursor no vídeo", on: cursor) { cursor.toggle() }
            HUDButton(symbol: "cursorarrow.click.2", title: "Cliques", help: "Destacar cliques", on: clicks) { clicks.toggle() }
            HUDButton(symbol: "keyboard", title: "Teclas", help: "Mostrar teclas pressionadas", on: keys) { keys.toggle() }
            HUDButton(symbol: "3.circle", title: "Contagem", help: "Contagem regressiva de 3 s", on: countdown) { countdown.toggle() }
            HUDDivider()
            HUDButton(symbol: "rectangle.dashed", title: "Tela inteira", help: "Usar a tela inteira") { fullScreen() }
            VStack(spacing: 2) {
                Text(size).font(.system(size: 11, weight: .semibold).monospacedDigit())
                Text("px").font(.system(size: 9)).foregroundStyle(.secondary)
            }.frame(minWidth: 64)
            HUDDivider()
            HUDButton(symbol: "xmark", title: "Cancelar", help: "Cancelar  esc") { cancel() }
            Button(action: record) {
                HStack(spacing: 7) {
                    Circle().fill(.white).frame(width: 9, height: 9)
                    Text(gif ? "Gravar GIF" : "Gravar").font(.system(size: 13, weight: .semibold))
                }
                .padding(.horizontal, 16).frame(height: 40)
                .background(Capsule().fill(Color(red: 0.93, green: 0.22, blue: 0.24)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Começar a gravar  ↩")
            .padding(.leading, 4)
        }
        .modifier(HUDBackground())
    }

    private func modeButton(_ t: String, _ s: String, selected: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            HStack(spacing: 5) { Image(systemName: s); Text(t) }
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 10).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Color.white.opacity(0.22) : .clear))
                .foregroundStyle(selected ? .white : .white.opacity(0.6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    /// Microfone: clique liga/desliga; a seta escolhe o dispositivo.
    private var micButton: some View {
        HStack(spacing: 0) {
            HUDButton(symbol: mic ? "mic.fill" : "mic.slash", title: "Microfone", help: "Gravar o microfone", on: mic) {
                mic.toggle()
                if mic && !Permissions.isGranted(.microphone) { Permissions.request(.microphone) }
            }
            Menu {
                Button { micID = "" } label: { Label("Padrão do sistema", systemImage: micID.isEmpty ? "checkmark" : "") }
                Divider()
                ForEach(Self.microphones(), id: \.uniqueID) { d in
                    Button { micID = d.uniqueID; mic = true } label: { Label(d.localizedName, systemImage: micID == d.uniqueID ? "checkmark" : "") }
                }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 18)
            .help("Escolher microfone")
        }
    }

    static func microphones() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }
}

// MARK: - Dica antes de selecionar

struct SelectionHintHUD: View {
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "rectangle.dashed").font(.system(size: 13, weight: .semibold))
            Text(text).font(.system(size: 12, weight: .medium))
            Text("esc").font(.system(size: 10, weight: .semibold)).padding(.horizontal, 5).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.15)))
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .modifier(HUDBackground())
    }
}
