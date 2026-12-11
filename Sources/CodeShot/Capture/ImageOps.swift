import AppKit
import ImageIO
import UniformTypeIdentifiers

enum CaptureError: LocalizedError {
    case noDisplay, noWindow, writeFailed, cancelled
    var errorDescription: String? {
        switch self {
        case .noDisplay: return "Tela não encontrada"
        case .noWindow: return "Janela não encontrada"
        case .writeFailed: return "Falha ao gravar arquivo"
        case .cancelled: return "Cancelado"
        }
    }
}

enum ImageOps {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    static func context(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: max(1, width), height: max(1, height), bitsPerComponent: 8, bytesPerRow: 0,
                  space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    /// Recorta em coordenadas de pixel com origem no topo-esquerdo.
    static func crop(_ img: CGImage, _ r: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        return img.cropping(to: r.integral.intersection(bounds))
    }

    static func scale(_ img: CGImage, by f: CGFloat) -> CGImage {
        let w = Int((CGFloat(img.width) * f).rounded()), h = Int((CGFloat(img.height) * f).rounded())
        guard let ctx = context(width: w, height: h) else { return img }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? img
    }

    static func addBorder(_ img: CGImage, color: NSColor = NSColor.black.withAlphaComponent(0.25), width: CGFloat = 1) -> CGImage {
        guard let ctx = context(width: img.width, height: img.height) else { return img }
        let r = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        ctx.draw(img, in: r)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(width * 2)
        ctx.stroke(r)
        return ctx.makeImage() ?? img
    }

    /// Compõe captura de janela sobre fundo (papel de parede / cor) com margem. `padding` em pixels.
    static func composeWindow(_ img: CGImage, background: NSImage?, color: NSColor?, padding: CGFloat) -> CGImage {
        let w = img.width + Int(padding * 2), h = img.height + Int(padding * 2)
        guard let ctx = context(width: w, height: h) else { return img }
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        if let color {
            ctx.setFillColor(color.cgColor); ctx.fill(full)
        } else if let bg = background, let cg = bg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            // aspect-fill
            let s = max(CGFloat(w) / CGFloat(cg.width), CGFloat(h) / CGFloat(cg.height))
            let dw = CGFloat(cg.width) * s, dh = CGFloat(cg.height) * s
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: (CGFloat(w) - dw) / 2, y: (CGFloat(h) - dh) / 2, width: dw, height: dh))
        }
        ctx.draw(img, in: CGRect(x: padding, y: padding, width: CGFloat(img.width), height: CGFloat(img.height)))
        return ctx.makeImage() ?? img
    }

    static func desktopWallpaper(for screen: NSScreen) -> NSImage? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        return NSImage(contentsOf: url)
    }

    // MARK: Arquivos

    static func utType(for format: String) -> UTType {
        switch format {
        case "jpeg", "jpg": return .jpeg
        case "heic": return .heic
        case "tiff": return .tiff
        case "gif": return .gif
        default: return .png
        }
    }

    static func ext(for format: String) -> String {
        switch format { case "jpeg": return "jpg"; default: return format }
    }

    /// Grava imagem; `pointScale` define DPI (2 = 144 dpi → exibida em tamanho de pontos).
    static func write(_ img: CGImage, to url: URL, format: String, pointScale: CGFloat = 1, quality: Double? = nil) throws {
        let type = utType(for: format)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw CaptureError.writeFailed }
        var props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * pointScale,
            kCGImagePropertyDPIHeight: 72 * pointScale,
        ]
        if format == "jpeg" || format == "heic" { props[kCGImageDestinationLossyCompressionQuality] = quality ?? Prefs.double(PK.jpegQuality) }
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CaptureError.writeFailed }
    }

    static func pngData(_ img: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// Carrega imagem e deduz a escala Retina pelo DPI.
    static func load(_ url: URL) -> (image: CGImage, scale: CGFloat)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let dpi = (props?[kCGImagePropertyDPIWidth] as? Double) ?? 72
        return (img, max(1, CGFloat((dpi / 72).rounded())))
    }

    static func thumbnail(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    static func imageFromPasteboard() -> CGImage? {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL],
           let u = urls.first, let l = load(u) { return l.image }
        guard let img = NSImage(pasteboard: pb) else { return nil }
        return img.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    static func nsImage(_ img: CGImage, scale: CGFloat) -> NSImage {
        NSImage(cgImage: img, size: NSSize(width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale))
    }

    /// Copia para a área de transferência conforme preferência (arquivo e/ou imagem).
    /// Cópia instantânea: PNG/TIFF só são codificados quando alguém cola (data provider).
    @MainActor static func copyToPasteboard(image: CGImage?, file: URL?, scale: CGFloat = 1) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let mode = Prefs.int(PK.copyBehaviour)
        var objects: [NSPasteboardWriting] = []
        if mode != 2, let image {
            let item = NSPasteboardItem()
            let provider = LazyImageProvider(image: image, scale: scale)
            LazyImageProvider.current = provider
            item.setDataProvider(provider, forTypes: [.png, .tiff])
            if mode == 0, let file { item.setString(file.absoluteString, forType: .fileURL) }
            objects.append(item)
        } else if let file {
            objects.append(file as NSURL)
        }
        pb.writeObjects(objects)
    }
}

/// Fornece PNG/TIFF sob demanda para a área de transferência.
final class LazyImageProvider: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    nonisolated(unsafe) static var current: LazyImageProvider?
    let image: CGImage
    let scale: CGFloat
    private var png: Data?

    init(image: CGImage, scale: CGFloat) { self.image = image; self.scale = scale }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        if type == .png {
            if png == nil { png = ImageOps.pngData(image) }
            if let png { item.setData(png, forType: .png) }
        } else if type == .tiff {
            let rep = NSBitmapImageRep(cgImage: image)
            rep.size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
            if let tiff = rep.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        }
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {}
}
