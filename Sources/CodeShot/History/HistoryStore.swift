import AppKit

struct HistoryItem: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case image, video, gif }
    var id: String
    var fileName: String
    var kind: Kind
    var created: Date
    var scale: CGFloat
    var exportedPath: String?

    var isImage: Bool { kind == .image }
}

/// Histórico local: uma pasta por item em ~/Library/Application Support/CodeShot/media/<id>/
/// e um índice JSON. Itens além da retenção são apagados periodicamente.
@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()

    @Published private(set) var items: [HistoryItem] = []
    let root: URL
    private let indexURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CodeShot", isDirectory: true)
        root = base.appendingPathComponent("media", isDirectory: true)
        indexURL = base.appendingPathComponent("history.json")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        load()
    }

    func url(for item: HistoryItem) -> URL {
        root.appendingPathComponent(item.id, isDirectory: true).appendingPathComponent(item.fileName)
    }

    func item(id: String) -> HistoryItem? { items.first { $0.id == id } }

    private static func newID() -> String {
        let chars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
        return "media_" + String((0..<10).map { _ in chars.randomElement()! })
    }

    private func folder(_ id: String) throws -> URL {
        let dir = root.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Reserva id/nome sem gravar: permite abrir editor/copiar antes do arquivo existir.
    func reserve(scale: CGFloat, baseName: String, format: String) throws -> HistoryItem {
        let id = Self.newID()
        let name = "\(baseName).\(ImageOps.ext(for: format))"
        _ = try folder(id)
        return HistoryItem(id: id, fileName: name, kind: .image, created: Date(), scale: scale)
    }

    /// Codifica e grava a imagem fora da main thread; registra o item no índice ao terminar.
    func commit(_ item: HistoryItem, image: CGImage, format: String) async -> Bool {
        let url = url(for: item)
        let scale = item.scale
        let quality = Prefs.double(PK.jpegQuality)
        let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
            (try? ImageOps.write(image, to: url, format: format, pointScale: scale, quality: quality)) != nil
        }.value
        guard ok else { return false }
        items.insert(item, at: 0)
        save()
        return true
    }

    func add(image: CGImage, scale: CGFloat, baseName: String, format: String) throws -> HistoryItem {
        let id = Self.newID()
        let name = "\(baseName).\(ImageOps.ext(for: format))"
        let url = try folder(id).appendingPathComponent(name)
        try ImageOps.write(image, to: url, format: format, pointScale: scale)
        let item = HistoryItem(id: id, fileName: name, kind: .image, created: Date(), scale: scale)
        items.insert(item, at: 0)
        save()
        return item
    }

    /// Move um arquivo (vídeo/GIF) para o histórico.
    func addFile(_ src: URL, kind: HistoryItem.Kind, baseName: String) throws -> HistoryItem {
        let id = Self.newID()
        let name = "\(baseName).\(src.pathExtension)"
        let dst = try folder(id).appendingPathComponent(name)
        try FileManager.default.moveItem(at: src, to: dst)
        let item = HistoryItem(id: id, fileName: name, kind: kind, created: Date(), scale: 1)
        items.insert(item, at: 0)
        save()
        return item
    }

    /// Substitui a imagem de um item (ex.: após editar no Anotar).
    func replaceImage(of item: HistoryItem, with image: CGImage, scale: CGFloat) {
        let fmt = URL(fileURLWithPath: item.fileName).pathExtension
        try? ImageOps.write(image, to: url(for: item), format: fmt == "jpg" ? "jpeg" : fmt, pointScale: scale)
        objectWillChange.send()
    }

    func markExported(_ item: HistoryItem, to url: URL) {
        guard let i = items.firstIndex(of: item) else { return }
        items[i].exportedPath = url.path
        save()
    }

    func delete(_ item: HistoryItem) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(item.id, isDirectory: true))
        items.removeAll { $0.id == item.id }
        save()
    }

    func deleteAll() { items.forEach { try? FileManager.default.removeItem(at: root.appendingPathComponent($0.id)) }; items.removeAll(); save() }

    /// Retenção: 1, 3, 7 ou 30 dias. 0 = não guardar (apaga após 10 min, tempo para o Acesso Rápido).
    func cleanup() {
        let days = Prefs.int(PK.historyRetentionDays)
        let maxAge: TimeInterval = days == 0 ? 600 : TimeInterval(days) * 86_400
        let cutoff = Date().addingTimeInterval(-maxAge)
        let open = QuickAccessManager.shared.openItemIDs
        for item in items where item.created < cutoff && !open.contains(item.id) { delete(item) }
        // remove itens cujo arquivo sumiu
        items.removeAll { !FileManager.default.fileExists(atPath: url(for: $0).path) }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        items = (try? dec.decode([HistoryItem].self, from: data)) ?? []
    }

    private func save() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(items) { try? data.write(to: indexURL, options: .atomic) }
    }
}

/// Pipeline pós-captura: processa, grava no histórico e executa a matriz "Após a captura".
@MainActor
enum CaptureDelivery {
    static func deliverImage(_ raw: CGImage, scale rawScale: CGFloat, context: FileNaming.Context,
                             actions: Set<AfterAction>?, forcePNG: Bool = false) {
        var img = raw
        var scale = rawScale
        if Prefs.bool(PK.downscaleRetina) && scale > 1 {
            img = ImageOps.scale(img, by: 1 / scale)
            scale = 1
        }
        if Prefs.bool(PK.addBorder) { img = ImageOps.addBorder(img) }

        var name = FileNaming.make(context: context)
        if Prefs.bool(PK.askNameAfterCapture), let n = FilePrompts.askName(default: name), !n.isEmpty { name = n }
        if Prefs.bool(PK.add2xSuffix) && scale >= 2 { name += "@2x" }
        let format = forcePNG ? "png" : Prefs.string(PK.screenshotFormat)

        let item: HistoryItem
        do { item = try HistoryStore.shared.reserve(scale: scale, baseName: name, format: format) } catch {
            Sound.play(.error)
            Toast.show("Não foi possível salvar: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill", duration: 3)
            return
        }
        Sound.play(.shutter)
        let acts = actions ?? Prefs.actions(PK.afterScreenshot)
        let fileURL = HistoryStore.shared.url(for: item)

        // Imediato: nada disso precisa do arquivo gravado.
        if acts.contains(.copy) { ImageOps.copyToPasteboard(image: img, file: fileURL, scale: scale) }
        if acts.contains(.annotate) {
            AnnotateWindowController.open(image: img, scale: scale, historyItem: item)
        } else if acts.contains(.pin) {
            PinWindowController.show(image: img, scale: scale)
        }
        if acts.isEmpty || acts == [.copy] { Toast.show(acts.isEmpty ? "Captura guardada no histórico" : "Copiado") }

        // Gravação em segundo plano; depois o que depende do arquivo.
        Task { @MainActor in
            guard await HistoryStore.shared.commit(item, image: img, format: format) else {
                Sound.play(.error)
                Toast.show("Não foi possível salvar a captura", symbol: "exclamationmark.triangle.fill", duration: 3)
                return
            }
            if acts.contains(.save) { saveToExport(item) }
            // Com o editor aberto, o Acesso Rápido seria uma segunda janela da mesma imagem.
            if acts.contains(.overlay) && !acts.contains(.annotate) { QuickAccessManager.shared.show(item) }
        }
    }

    static func deliverRecording(_ url: URL, kind: HistoryItem.Kind) {
        let name = FileNaming.make()
        do {
            let item = try HistoryStore.shared.addFile(url, kind: kind, baseName: name)
            Sound.play(.done)
            run(Prefs.actions(PK.afterRecording), item: item, image: nil)
            if kind == .video && Prefs.bool(PK.openEditorAfterRecording) {
                VideoEditorWindowController.open(url: HistoryStore.shared.url(for: item), historyItem: item)
            }
        } catch {
            Toast.show("Falha ao guardar gravação: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill", duration: 3)
        }
    }

    static func run(_ actions: Set<AfterAction>, item: HistoryItem, image: CGImage?) {
        let fileURL = HistoryStore.shared.url(for: item)
        var exported: URL?
        if actions.contains(.save) { exported = saveToExport(item) }
        if actions.contains(.copy) {
            ImageOps.copyToPasteboard(image: image, file: exported ?? fileURL, scale: item.scale)
        }
        if actions.contains(.overlay) { QuickAccessManager.shared.show(item) }
        if item.isImage, let image {
            if actions.contains(.annotate) { AnnotateWindowController.open(image: image, scale: item.scale, historyItem: item) }
            if actions.contains(.pin) { PinWindowController.show(image: image, scale: item.scale) }
        }
        if actions.isEmpty || (actions == [.copy]) { Toast.show(actions.isEmpty ? "Captura guardada no histórico" : "Copiado") }
    }

    @discardableResult
    static func saveToExport(_ item: HistoryItem, ask: Bool = false) -> URL? {
        let src = HistoryStore.shared.url(for: item)
        let base = (item.fileName as NSString).deletingPathExtension
        let ext = (item.fileName as NSString).pathExtension
        let dst: URL
        if ask {
            guard let u = FilePrompts.save(suggestedName: item.fileName, types: [ImageOps.utType(for: ext == "jpg" ? "jpeg" : ext)]) else { return nil }
            dst = u
            try? FileManager.default.removeItem(at: u)
        } else {
            try? FileManager.default.createDirectory(at: Prefs.exportURL, withIntermediateDirectories: true)
            dst = FileNaming.uniqueURL(in: Prefs.exportURL, base: base, ext: ext)
        }
        do {
            try FileManager.default.copyItem(at: src, to: dst)
            HistoryStore.shared.markExported(item, to: dst)
            return dst
        } catch {
            Toast.show("Falha ao salvar: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill")
            return nil
        }
    }
}
