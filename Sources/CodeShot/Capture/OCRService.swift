import AppKit
import Vision

/// Reconhecimento de texto (Vision) + leitura de QR/códigos de barras.
enum OCRService {
    struct Result {
        let text: String
        let links: [URL]
    }

    static func recognize(_ image: CGImage) async throws -> Result {
        let keepBreaks = Prefs.bool(PK.ocrKeepLineBreaks)
        let lang = Prefs.string(PK.ocrLanguage)
        let detectLinks = Prefs.bool(PK.ocrDetectLinks)
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let text = VNRecognizeTextRequest()
                text.recognitionLevel = .accurate
                text.usesLanguageCorrection = true
                if lang == "auto" || lang.isEmpty {
                    text.automaticallyDetectsLanguage = true
                } else {
                    text.recognitionLanguages = [lang]
                }
                let codes = VNDetectBarcodesRequest()
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do { try handler.perform([text, codes]) } catch { cont.resume(throwing: error); return }

                // Ordena por linha (topo → base), depois esquerda → direita.
                let obs = (text.results ?? []).sorted { a, b in
                    abs(a.boundingBox.midY - b.boundingBox.midY) > 0.01 ? a.boundingBox.midY > b.boundingBox.midY
                                                                       : a.boundingBox.minX < b.boundingBox.minX
                }
                let lines = obs.compactMap { $0.topCandidates(1).first?.string }
                var out = lines.joined(separator: keepBreaks ? "\n" : " ")
                let payloads = (codes.results ?? []).compactMap { $0.payloadStringValue }
                if !payloads.isEmpty { out = ([out] + payloads).filter { !$0.isEmpty }.joined(separator: "\n") }
                cont.resume(returning: Result(text: out, links: detectLinks ? links(in: out) : []))
            }
        }
    }

    static func links(in text: String) -> [URL] {
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return det.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url)
    }
}
