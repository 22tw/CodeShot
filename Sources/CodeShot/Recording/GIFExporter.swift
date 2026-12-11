import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Converte vídeo em GIF animado: amostra no FPS alvo, redimensiona e funde quadros quase idênticos
/// (acumulando o atraso) — quanto menor a qualidade, mais agressiva a fusão.
enum GIFExporter {
    static func export(video: URL, to out: URL, fps: Int, maxWidth: Int, quality: Double,
                       timeRange: CMTimeRange? = nil, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        let asset = AVURLAsset(url: video)
        let duration = try await asset.load(.duration)
        let range = timeRange ?? CMTimeRange(start: .zero, duration: duration)
        let fps = max(1, min(fps, 50))
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: CMTimeScale(fps * 2))
        if maxWidth > 0 { gen.maximumSize = CGSize(width: maxWidth, height: 100_000) }

        let total = max(1, Int(range.duration.seconds * Double(fps)))
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, total, nil) else {
            throw CaptureError.writeFailed
        }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)

        let threshold = (1 - min(max(quality, 0), 1)) * 10 + 0.5   // diferença média (0–255) abaixo da qual funde
        let frameDelay = 1.0 / Double(fps)
        var held: CGImage?
        var heldSig: [UInt8] = []
        var heldDelay = 0.0

        func flush() {
            guard let h = held else { return }
            let props = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: max(0.02, heldDelay),
                                                          kCGImagePropertyGIFUnclampedDelayTime: max(0.02, heldDelay)]] as CFDictionary
            CGImageDestinationAddImage(dest, h, props)
        }

        for i in 0..<total {
            let t = CMTimeAdd(range.start, CMTime(seconds: Double(i) / Double(fps), preferredTimescale: 600))
            guard let (img, _) = try? await gen.image(at: t) else { continue }
            let sig = signature(img)
            if held != nil, diff(sig, heldSig) < threshold {
                heldDelay += frameDelay
            } else {
                flush()
                held = img; heldSig = sig; heldDelay = frameDelay
            }
            progress?(Double(i + 1) / Double(total))
        }
        flush()
        guard CGImageDestinationFinalize(dest) else { throw CaptureError.writeFailed }
    }

    /// Miniatura 24×24 em tons de cinza para comparar quadros.
    private static func signature(_ img: CGImage) -> [UInt8] {
        let n = 24
        var buf = [UInt8](repeating: 0, count: n * n)
        buf.withUnsafeMutableBytes { p in
            guard let ctx = CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.interpolationQuality = .low
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        return buf
    }

    private static func diff(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        var s = 0
        for i in a.indices { s += abs(Int(a[i]) - Int(b[i])) }
        return Double(s) / Double(a.count)
    }
}
