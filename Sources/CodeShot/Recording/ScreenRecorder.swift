import AVFoundation
import ScreenCaptureKit

/// Gravação de tela: SCStream (vídeo + áudio do sistema) + AVCaptureSession (microfone) → AVAssetWriter (MP4/H.264/AAC).
/// Pausa é feita descartando amostras e re-carimbando timestamps depois.
final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Options {
        var filter: SCContentFilter
        var sourceRect: CGRect      // pontos, relativo à tela, origem topo-esquerdo
        var pixelSize: CGSize       // tamanho final (par)
        var fps: Int
        var showCursor: Bool
        var systemAudio: Bool
        var mic: Bool
        var micDeviceID: String
        var mono: Bool
    }

    let outputURL: URL
    private let opts: Options
    private let queue = DispatchQueue(label: "codeshot.recorder")
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var sysAudioInput: AVAssetWriterInput?
    private var micInput: AVAssetWriterInput?
    private var micSession: AVCaptureSession?

    private var sessionStarted = false
    private var paused = false
    private var pauseStartedAt: CMTime?
    private var timeOffset = CMTime.zero
    private var lastVideoPTS = CMTime.invalid
    var onError: ((Error) -> Void)?

    init(options: Options) {
        opts = options
        outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("codeshot-\(UUID().uuidString).mp4")
    }

    func start() async throws {
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let width = Int(opts.pixelSize.width), height = Int(opts.pixelSize.height)
        let bitrate = max(2_000_000, Int(Double(width * height * opts.fps) * 0.12))
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: opts.fps,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: opts.fps * 2,
            ],
        ])
        v.expectsMediaDataInRealTime = true
        writer.add(v)
        videoInput = v

        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: opts.mono ? 1 : 2,
            AVEncoderBitRateKey: opts.mono ? 96_000 : 160_000,
        ]
        if opts.systemAudio {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            a.expectsMediaDataInRealTime = true
            writer.add(a); sysAudioInput = a
        }
        if opts.mic {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            a.expectsMediaDataInRealTime = true
            writer.add(a); micInput = a
        }
        guard writer.startWriting() else { throw writer.error ?? CaptureError.writeFailed }
        self.writer = writer

        let cfg = SCStreamConfiguration()
        cfg.sourceRect = opts.sourceRect
        cfg.width = width
        cfg.height = height
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(opts.fps))
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.queueDepth = 6
        cfg.showsCursor = opts.showCursor
        cfg.colorSpaceName = CGColorSpace.sRGB
        if opts.systemAudio {
            cfg.capturesAudio = true
            cfg.excludesCurrentProcessAudio = true
            cfg.sampleRate = 48_000
            cfg.channelCount = opts.mono ? 1 : 2
        }
        let s = SCStream(filter: opts.filter, configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if opts.systemAudio { try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        stream = s
        try await s.startCapture()

        if opts.mic { try startMic() }
    }

    private func startMic() throws {
        let session = AVCaptureSession()
        let device = (opts.micDeviceID.isEmpty ? nil : AVCaptureDevice(uniqueID: opts.micDeviceID)) ?? AVCaptureDevice.default(for: .audio)
        guard let device else { return }
        let input = try AVCaptureDeviceInput(device: device)
        if session.canAddInput(input) { session.addInput(input) }
        let out = AVCaptureAudioDataOutput()
        out.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: opts.mono ? 1 : 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
        ]
        out.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(out) { session.addOutput(out) }
        session.startRunning()
        micSession = session
    }

    // MARK: Pausa

    func pause() {
        queue.async {
            guard !self.paused else { return }
            self.paused = true
            self.pauseStartedAt = CMClockGetTime(CMClockGetHostTimeClock())
        }
    }

    func resume() {
        queue.async {
            guard self.paused else { return }
            if let p = self.pauseStartedAt, self.sessionStarted {
                self.timeOffset = CMTimeAdd(self.timeOffset, CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), p))
            }
            self.pauseStartedAt = nil
            self.paused = false
        }
    }

    // MARK: Fim

    /// Encerra e devolve o arquivo (ou `nil` se nada foi gravado).
    func stop() async -> URL? {
        try? await stream?.stopCapture()
        stream = nil
        micSession?.stopRunning()
        micSession = nil
        let finished: Bool = await withCheckedContinuation { cont in
            queue.async {
                guard let writer = self.writer, self.sessionStarted else {
                    self.writer?.cancelWriting()
                    cont.resume(returning: false)
                    return
                }
                if self.lastVideoPTS.isValid { writer.endSession(atSourceTime: self.lastVideoPTS) }
                self.videoInput?.markAsFinished()
                self.sysAudioInput?.markAsFinished()
                self.micInput?.markAsFinished()
                writer.finishWriting { cont.resume(returning: writer.status == .completed) }
            }
        }
        return finished ? outputURL : nil
    }

    func discard() async {
        _ = await stop()
        try? FileManager.default.removeItem(at: outputURL)
    }

    // MARK: Amostras

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sb.isValid else { return }
        switch type {
        case .screen:
            guard let atts = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let raw = atts.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
            append(sb, to: videoInput, isVideo: true)
        case .audio:
            append(sb, to: sysAudioInput, isVideo: false)
        default: break
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        append(sb, to: micInput, isVideo: false)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError?(error)
    }

    /// Roda sempre na `queue`.
    private func append(_ sb: CMSampleBuffer, to input: AVAssetWriterInput?, isVideo: Bool) {
        guard !paused, let writer, writer.status == .writing, let input else { return }
        if !sessionStarted {
            guard isVideo else { return } // a sessão começa no primeiro quadro de vídeo
            writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(sb))
            sessionStarted = true
        }
        var buf = sb
        if timeOffset > .zero, let shifted = retime(sb, by: timeOffset) { buf = shifted }
        if isVideo { lastVideoPTS = CMSampleBufferGetPresentationTimeStamp(buf) }
        if input.isReadyForMoreMediaData { input.append(buf) }
    }

    private func retime(_ sb: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sb, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        var infos = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        CMSampleBufferGetSampleTimingInfoArray(sb, entryCount: count, arrayToFill: &infos, entriesNeededOut: &count)
        for i in infos.indices {
            infos[i].presentationTimeStamp = CMTimeSubtract(infos[i].presentationTimeStamp, offset)
            if infos[i].decodeTimeStamp.isValid { infos[i].decodeTimeStamp = CMTimeSubtract(infos[i].decodeTimeStamp, offset) }
        }
        var out: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sb, sampleTimingEntryCount: count, sampleTimingArray: &infos, sampleBufferOut: &out)
        return out
    }
}
