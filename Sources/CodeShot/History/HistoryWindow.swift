import AppKit
import SwiftUI

@MainActor
final class HistoryWindowController: NSObject, NSWindowDelegate {
    private static var shared: HistoryWindowController?
    private let window: NSWindow

    static func show() {
        if shared == nil { shared = HistoryWindowController() ; AppPolicy.documentOpened() }
        shared?.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private override init() {
        window = NSWindow(contentViewController: NSHostingController(rootView: HistoryView(store: HistoryStore.shared)))
        super.init()
        window.title = "Histórico de Capturas"
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.setContentSize(NSSize(width: 820, height: 560))
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
    }

    func windowWillClose(_ notification: Notification) {
        Self.shared = nil
        AppPolicy.documentClosed()
    }
}

private struct HistoryView: View {
    @ObservedObject var store: HistoryStore
    @Local private var filter = 0
    @AppStorage(PK.historyRetentionDays) var retention = 7

    private var filtered: [HistoryItem] {
        switch filter {
        case 1: return store.items.filter { $0.kind == .image }
        case 2: return store.items.filter { $0.kind != .image }
        default: return store.items
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $filter) {
                    Text("Tudo").tag(0); Text("Capturas").tag(1); Text("Vídeos e GIFs").tag(2)
                }.pickerStyle(.segmented).frame(width: 300)
                Spacer()
                Text("Retenção: \(retention == 0 ? "não guardar" : "\(retention) dia(s)")").font(.caption).foregroundStyle(.secondary)
                Button("Abrir pasta") { NSWorkspace.shared.open(store.root) }
            }.padding(12)
            Divider()
            if filtered.isEmpty {
                ContentUnavailableView("Nada por aqui", systemImage: "clock.arrow.circlepath", description: Text("Suas capturas aparecerão aqui."))
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 14)], spacing: 14) {
                        ForEach(filtered) { item in HistoryCell(item: item, store: store) }
                    }.padding(14)
                }
            }
        }
    }
}

private struct HistoryCell: View {
    let item: HistoryItem
    let store: HistoryStore
    @Local private var thumb: NSImage? = nil

    var body: some View {
        let url = store.url(for: item)
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12))
                if let thumb { Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fit).padding(4) }
                else { Image(systemName: item.kind == .image ? "photo" : "film").font(.title).foregroundStyle(.secondary) }
            }
            .frame(height: 120)
            .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
            .onTapGesture(count: 2) { open() }
            Text(item.fileName).font(.caption).lineLimit(1).truncationMode(.middle)
            Text(item.created.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
        }
        .contextMenu {
            Button("Mostrar no Acesso Rápido") { QuickAccessManager.shared.show(item) }
            if item.isImage { Button("Abrir no Editor") { open() } }
            if item.kind == .video { Button("Editar vídeo") { open() } }
            Button("Copiar") {
                ImageOps.copyToPasteboard(image: item.isImage ? ImageOps.load(url)?.image : nil, file: url, scale: item.scale)
            }
            Button("Salvar no local de exportação") { CaptureDelivery.saveToExport(item) }
            Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Divider()
            Button("Apagar", role: .destructive) { store.delete(item) }
        }
        .task {
            if item.isImage || item.kind == .gif, let t = ImageOps.thumbnail(url, maxPixel: 400) { thumb = NSImage(cgImage: t, size: .zero) }
        }
    }

    private func open() {
        let url = store.url(for: item)
        if item.isImage, let l = ImageOps.load(url) { AnnotateWindowController.open(image: l.image, scale: item.scale, historyItem: item) }
        else if item.kind == .video { VideoEditorWindowController.open(url: url, historyItem: item) }
        else { NSWorkspace.shared.open(url) }
    }
}
