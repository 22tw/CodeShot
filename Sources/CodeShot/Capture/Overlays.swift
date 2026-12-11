import AppKit
import SwiftUI

/// Contagem regressiva central (Self-Timer e início de gravação).
@MainActor
enum Countdown {
    private static var panel: NSPanel?

    static func run(seconds: Int, on screen: NSScreen, completion: @escaping (Bool) -> Void) {
        guard seconds > 0 else { completion(true); return }
        let model = CountdownModel(remaining: seconds)
        let size = CGSize(width: 180, height: 180)
        let p = KeyPanel(contentRect: CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2,
                                             width: size.width, height: size.height),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .screenSaver
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = NSHostingView(rootView: CountdownView(model: model))
        p.onEscape = {
            model.cancelled = true
        }
        p.orderFrontRegardless()
        p.makeKey()
        panel = p
        tick(model, completion)
    }

    private static func tick(_ model: CountdownModel, _ completion: @escaping (Bool) -> Void) {
        if model.cancelled { panel?.orderOut(nil); panel = nil; completion(false); return }
        if model.remaining <= 0 {
            panel?.orderOut(nil); panel = nil
            // pequena espera para a janela sumir antes da captura
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { completion(true) }
            return
        }
        NSSound(named: "Tink")?.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated {
                model.remaining -= 1
                tick(model, completion)
            }
        }
    }
}

final class CountdownModel: ObservableObject {
    @Published var remaining: Int
    var cancelled = false
    init(remaining: Int) { self.remaining = remaining }
}

private struct CountdownView: View {
    @ObservedObject var model: CountdownModel
    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.7))
            Text("\(max(model.remaining, 0))")
                .font(.system(size: 88, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .contentTransition(.numericText())
                .animation(.easeInOut, value: model.remaining)
        }
        .overlay(alignment: .bottom) { Text("Esc cancela").font(.caption).foregroundStyle(.white.opacity(0.7)).padding(.bottom, 22) }
    }
}

/// Painel que aceita teclado sem ativar o app.
class KeyPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() } else { super.keyDown(with: event) }
    }
}
