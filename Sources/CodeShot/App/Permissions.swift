import AppKit
import AVFoundation
import Combine
import SwiftUI

enum PermissionKind: String, CaseIterable, Identifiable {
    case screen, accessibility, microphone, camera
    var id: String { rawValue }
    var title: String {
        switch self {
        case .screen: return "Gravação de Tela"
        case .accessibility: return "Acessibilidade"
        case .microphone: return "Microfone"
        case .camera: return "Câmera"
        }
    }
    var detail: String {
        switch self {
        case .screen: return "Necessária para qualquer captura ou gravação."
        case .accessibility: return "Destaque de cliques, teclas pressionadas e rolagem automática."
        case .microphone: return "Gravar narração durante vídeos."
        case .camera: return "Reservada para sobreposição de webcam."
        }
    }
    var symbol: String {
        switch self {
        case .screen: return "rectangle.inset.filled.and.person.filled"
        case .accessibility: return "accessibility"
        case .microphone: return "mic"
        case .camera: return "video"
        }
    }
    var settingsURL: URL {
        let base = "x-apple.systempreferences:com.apple.preference.security?"
        switch self {
        case .screen: return URL(string: base + "Privacy_ScreenCapture")!
        case .accessibility: return URL(string: base + "Privacy_Accessibility")!
        case .microphone: return URL(string: base + "Privacy_Microphone")!
        case .camera: return URL(string: base + "Privacy_Camera")!
        }
    }
}

enum Permissions {
    static func isGranted(_ k: PermissionKind) -> Bool {
        switch k {
        case .screen: return CGPreflightScreenCaptureAccess()
        case .accessibility: return AXIsProcessTrusted()
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .camera: return AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        }
    }

    static func request(_ k: PermissionKind, completion: @escaping @Sendable (Bool) -> Void = { _ in }) {
        switch k {
        case .screen:
            let ok = CGRequestScreenCaptureAccess()
            if !ok { NSWorkspace.shared.open(k.settingsURL) }
            completion(ok)
        case .accessibility:
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            completion(AXIsProcessTrustedWithOptions(opts))
        case .microphone:
            AVCaptureDevice.requestAccess(for: .audio, completionHandler: completion)
        case .camera:
            AVCaptureDevice.requestAccess(for: .video, completionHandler: completion)
        }
    }

    /// Garante permissão de tela antes de capturar; mostra a janela de permissões se faltar.
    @MainActor static func ensureScreen() -> Bool {
        if isGranted(.screen) { return true }
        PermissionsWindowController.show()
        return false
    }
}

struct PermissionsView: View {
    @Local private var tick = 0
    let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(PermissionKind.allCases) { k in
                let granted = Permissions.isGranted(k)
                HStack(spacing: 12) {
                    Image(systemName: k.symbol).font(.title2).frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(k.title).font(.headline)
                        Text(k.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if granted {
                        Label("Concedida", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Conceder") { Permissions.request(k) }
                        Button { NSWorkspace.shared.open(k.settingsURL) } label: { Image(systemName: "gear") }
                            .help("Abrir Ajustes do Sistema")
                    }
                }
                .id("\(k.rawValue)-\(tick)")
            }
            Text("Após conceder Gravação de Tela, o macOS pode pedir para reabrir o CodeShot.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onReceive(timer) { _ in tick += 1 }
    }
}

@MainActor
enum PermissionsWindowController {
    private static var window: NSWindow?
    static func show() {
        if window == nil {
            let host = NSHostingController(rootView:
                VStack(alignment: .leading, spacing: 16) {
                    Text("Bem-vindo ao CodeShot").font(.largeTitle.bold())
                    Text("Conceda as permissões abaixo. Só Gravação de Tela é obrigatória.").foregroundStyle(.secondary)
                    PermissionsView()
                }.padding(24).frame(width: 560))
            let w = NSWindow(contentViewController: host)
            w.title = "Permissões"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            window = w
        }
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
