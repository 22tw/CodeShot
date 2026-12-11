import AppKit
import AVFoundation
import AVKit
import SwiftUI

/// Editor de vídeo pós-gravação: cortar (trim nativo do AVPlayerView), resolução, remover áudio, exportar MP4 ou GIF.
@MainActor
final class VideoEditorWindowController: NSObject, NSWindowDelegate {
    private static var open: [VideoEditorWindowController] = []

    let url: URL
    let historyItem: HistoryItem?
    let window: NSWindow
    let playerView = AVPlayerView()
    let model = VideoEditorModel()

    static func open(url: URL, historyItem: HistoryItem? = nil) {
        let c = VideoEditorWindowController(url: url, historyItem: historyItem)
        open.append(c)
        AppPolicy.documentOpened()
        c.window.makeKeyAndOrderFront(nil)
    }

    private init(url: URL, historyItem: HistoryItem?) {
        self.url = url
        self.historyItem = historyItem
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 620), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        super.init()
        playerView.player = AVPlayer(url: url)
        playerView.controlsStyle = .floating
        playerView.showsFrameSteppingButtons = true
        window.title = "Editor de Vídeo — \(url.lastPathComponent)"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: VideoEditorView(controller: self, model: model))
        window.center()
        Task { await model.load(url) }
    }

    func trim() {
        guard playerView.canBeginTrimming else { return }
        playerView.beginTrimming { [weak self] result in
            MainActor.assumeIsolated {
                guard let self, result == .okButton, let item = self.playerView.player?.currentItem else { return }
                let start = item.reversePlaybackEndTime.isValid ? item.reversePlaybackEndTime : .zero
                let end = item.forwardPlaybackEndTime.isValid ? item.forwardPlaybackEndTime : item.duration
                self.model.range = CMTimeRange(start: start, end: end)
            }
        }
    }

    func export(asGIF: Bool) {
        playerView.player?.pause()
        let range = model.range
        let removeAudio = model.removeAudio
        let preset = model.preset
        let base = historyItem.map { ($0.fileName as NSString).deletingPathExtension } ?? FileNaming.make()
        let ext = asGIF ? "gif" : "mp4"
        guard let dst = FilePrompts.save(suggestedName: "\(base).\(ext)", types: [asGIF ? .gif : .mpeg4Movie]) else { return }
        try? FileManager.default.removeItem(at: dst)
        model.busy = true
        model.progress = 0
        Task { @MainActor in
            defer { model.busy = false }
            do {
                if asGIF {
                    try await GIFExporter.export(video: url, to: dst, fps: Prefs.int(PK.gifFPS), maxWidth: Prefs.int(PK.gifMaxWidth),
                                                 quality: Prefs.double(PK.gifQuality), timeRange: range) { p in
                        Task { @MainActor in self.model.progress = p }
                    }
                } else {
                    try await Self.exportMP4(src: url, dst: dst, range: range, removeAudio: removeAudio, preset: preset)
                }
                Sound.play(.done)
                Toast.show("Exportado: \(dst.lastPathComponent)", symbol: "checkmark.circle.fill") { NSWorkspace.shared.activateFileViewerSelecting([dst]) }
            } catch {
                Toast.show("Falha na exportação: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill", duration: 4)
            }
        }
    }

    static func exportMP4(src: URL, dst: URL, range: CMTimeRange?, removeAudio: Bool, preset: String) async throws {
        let asset = AVURLAsset(url: src)
        var exportAsset: AVAsset = asset
        if removeAudio {
            let comp = AVMutableComposition()
            let duration = try await asset.load(.duration)
            if let v = try await asset.loadTracks(withMediaType: .video).first,
               let t = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try t.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: v, at: .zero)
                t.preferredTransform = try await v.load(.preferredTransform)
            }
            exportAsset = comp
        }
        guard let session = AVAssetExportSession(asset: exportAsset, presetName: preset) else { throw CaptureError.writeFailed }
        session.outputURL = dst
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        if let range { session.timeRange = range }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { c.resume() }
        }
        if session.status != .completed { throw session.error ?? CaptureError.writeFailed }
    }

    func windowWillClose(_ notification: Notification) {
        playerView.player?.pause()
        Self.open.removeAll { $0 === self }
        AppPolicy.documentClosed()
    }
}

final class VideoEditorModel: ObservableObject {
    @Published var range: CMTimeRange?
    @Published var removeAudio = false
    @Published var preset = AVAssetExportPresetHighestQuality
    @Published var busy = false
    @Published var progress = 0.0
    @Published var info = ""

    @MainActor func load(_ url: URL) async {
        let asset = AVURLAsset(url: url)
        guard let d = try? await asset.load(.duration),
              let v = try? await asset.loadTracks(withMediaType: .video).first,
              let size = try? await v.load(.naturalSize) else { return }
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        info = "\(Int(size.width))×\(Int(size.height)) · \(RecordingCoordinator.format(d.seconds)) · \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))"
    }
}

private struct PlayerHost: NSViewRepresentable {
    let view: AVPlayerView
    func makeNSView(context: Context) -> AVPlayerView { view }
    func updateNSView(_ nsView: AVPlayerView, context: Context) {}
}

private struct VideoEditorView: View {
    let controller: VideoEditorWindowController
    @ObservedObject var model: VideoEditorModel

    var body: some View {
        VStack(spacing: 0) {
            PlayerHost(view: controller.playerView).frame(minHeight: 360)
            Divider()
            HStack(spacing: 12) {
                Button { controller.trim() } label: { Label("Cortar", systemImage: "scissors") }
                if let r = model.range {
                    Text("\(RecordingCoordinator.format(r.start.seconds)) – \(RecordingCoordinator.format(r.end.seconds))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Picker("Resolução", selection: $model.preset) {
                    Text("Original").tag(AVAssetExportPresetHighestQuality)
                    Text("1080p").tag(AVAssetExportPreset1920x1080)
                    Text("720p").tag(AVAssetExportPreset1280x720)
                    Text("480p").tag(AVAssetExportPreset640x480)
                }.frame(width: 200)
                Toggle("Remover áudio", isOn: $model.removeAudio)
                Spacer()
                Text(model.info).font(.caption).foregroundStyle(.secondary)
                if model.busy { ProgressView(value: model.progress).frame(width: 80) }
                Button("Exportar GIF") { controller.export(asGIF: true) }.disabled(model.busy)
                Button("Exportar MP4") { controller.export(asGIF: false) }.buttonStyle(.borderedProminent).disabled(model.busy)
            }
            .padding(12)
        }
    }
}
