import AppKit
import SwiftUI

/// View AppKit que inicia um arrasto de arquivo (para Finder, Mail, Slack…).
final class FileDragSourceView: NSView, NSDraggingSource {
    var fileProvider: () -> URL? = { nil }
    var dragImage: () -> NSImage? = { nil }
    var onDragEnded: (Bool) -> Void = { _ in }
    var onDoubleClick: () -> Void = {}
    private var downEvent: NSEvent?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Na toolbar do editor o clique cairia na barra de título e arrastaria a janela.
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick(); return }
        downEvent = event
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = downEvent else { return }
        let d = hypot(event.locationInWindow.x - down.locationInWindow.x, event.locationInWindow.y - down.locationInWindow.y)
        guard d > 3, let url = fileProvider() else { return }
        downEvent = nil
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let img = dragImage() ?? NSWorkspace.shared.icon(forFile: url.path)
        let size = fit(img.size, max: 160)
        let p = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), contents: img)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) { downEvent = nil }

    private func fit(_ s: CGSize, max m: CGFloat) -> CGSize {
        guard s.width > 0, s.height > 0 else { return CGSize(width: m, height: m) }
        let f = min(m / s.width, m / s.height, 1)
        return CGSize(width: s.width * f, height: s.height * f)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy] : [.copy, .generic]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragEnded(operation != [])
    }
}

struct FileDragSource: NSViewRepresentable {
    var file: () -> URL?
    var image: () -> NSImage? = { nil }
    var onEnded: (Bool) -> Void = { _ in }
    var onDoubleClick: () -> Void = {}

    func makeNSView(context: Context) -> FileDragSourceView { FileDragSourceView() }
    func updateNSView(_ v: FileDragSourceView, context: Context) {
        v.fileProvider = file
        v.dragImage = image
        v.onDragEnded = onEnded
        v.onDoubleClick = onDoubleClick
    }
}
