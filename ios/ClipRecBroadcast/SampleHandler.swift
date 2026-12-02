import AVFoundation
import ReplayKit
import UIKit

final class SampleHandler: RPBroadcastSampleHandler {
    private let writeQueue = DispatchQueue(label: "com.example.cliprec.writer")
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var micAudioInput: AVAssetWriterInput?

    private var outputURL: URL?
    private var recordingID: String = ""
    private var sessionStarted = false
    private var finished = false
    private var firstPTS: CMTime = .invalid
    private var lastVideoPTS: CMTime = .invalid
    private var lastFramePTS: CMTime = .invalid
    private var videoWidth: Int = 0
    private var videoHeight: Int = 0
    private var lastSizeCheckAt: TimeInterval = 0

    // 毎秒 15 コマに間引き（文字がくっきり読める長辺1440px・超軽量＆省メモリ）
    private let minFrameInterval: Double = 1.0 / 15.5
    private let maxLongEdge: CGFloat = 1440.0
    private let targetVideoBitrate: Int = 1_500_000

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        writeQueue.sync {
            self.finished = false
            self.sessionStarted = false
            self.firstPTS = .invalid
            self.lastVideoPTS = .invalid
            self.lastFramePTS = .invalid
            self.lastSizeCheckAt = Date().timeIntervalSince1970

            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd_HHmmss"
            formatter.locale = Locale(identifier: "en_US_POSIX")
            let id = formatter.string(from: Date())
            self.recordingID = id
            let url = ClipRecConfig.recordingsDir.appendingPathComponent("\(id).mp4")
            try? FileManager.default.removeItem(at: url)
            self.outputURL = url
            ClipRecConfig.isRecordingActive = true
        }
    }

    override func broadcastPaused() {}
    override func broadcastResumed() {}

    override func broadcastFinished() {
        finalizeRecording()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }

        writeQueue.sync {
            autoreleasepool {
                guard !self.finished else { return }
                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                guard pts.isValid else { return }

                switch sampleBufferType {
                case .video:
                    if self.assetWriter == nil {
                        guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
                        let srcW = CGFloat(CVPixelBufferGetWidth(imageBuffer))
                        let srcH = CGFloat(CVPixelBufferGetHeight(imageBuffer))
                        if !self.setupWriter(srcW: srcW, srcH: srcH) {
                            return
                        }
                    }

                    if self.lastVideoPTS.isValid {
                        let dt = CMTimeGetSeconds(CMTimeSubtract(pts, self.lastVideoPTS))
                        if dt < self.minFrameInterval {
                            return
                        }
                    }

                    guard let writer = self.assetWriter, writer.status == .writing,
                          let vInput = self.videoInput else { return }

                    if !self.sessionStarted {
                        writer.startSession(atSourceTime: pts)
                        self.firstPTS = pts
                        self.sessionStarted = true
                    }

                    if vInput.isReadyForMoreMediaData {
                        if vInput.append(sampleBuffer) {
                            self.lastVideoPTS = pts
                            self.lastFramePTS = pts
                        }
                    }

                    let now = Date().timeIntervalSince1970
                    if now - self.lastSizeCheckAt >= 15.0 {
                        self.lastSizeCheckAt = now
                        self.checkSizeGuard()
                    }

                case .audioMic:
                    guard self.sessionStarted,
                          let writer = self.assetWriter, writer.status == .writing,
                          let aInput = self.micAudioInput,
                          aInput.isReadyForMoreMediaData else { return }
                    _ = aInput.append(sampleBuffer)

                case .audioApp:
                    break

                @unknown default:
                    break
                }
            }
        }
    }

    private func setupWriter(srcW: CGFloat, srcH: CGFloat) -> Bool {
        guard let url = outputURL, srcW > 0, srcH > 0 else { return false }

        let scale = min(1.0, maxLongEdge / max(srcW, srcH))
        let targetW = max(2, Int((srcW * scale) / 2.0) * 2)
        let targetH = max(2, Int((srcH * scale) / 2.0) * 2)
        self.videoWidth = targetW
        self.videoHeight = targetH

        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            writer.shouldOptimizeForNetworkUse = true

            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: targetW,
                AVVideoHeightKey: targetH,
                AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: targetVideoBitrate,
                    AVVideoExpectedSourceFrameRateKey: 15,
                    AVVideoMaxKeyFrameIntervalKey: 30,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264MainAutoLevel,
                    AVVideoAllowFrameReorderingKey: false
                ]
            ]

            let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            vInput.expectsMediaDataInRealTime = true
            guard writer.canAdd(vInput) else { return false }
            writer.add(vInput)

            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: 44100,
                AVEncoderBitRateKey: 64_000
            ]
            let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aInput.expectsMediaDataInRealTime = true
            if writer.canAdd(aInput) {
                writer.add(aInput)
                self.micAudioInput = aInput
            }

            guard writer.startWriting() else { return false }
            self.assetWriter = writer
            self.videoInput = vInput
            return true
        } catch {
            return false
        }
    }

    private func checkSizeGuard() {
        guard let url = outputURL else { return }
        let limit = max(2 * 1024 * 1024, ClipRecConfig.maxSizeBytes - 400_000)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        if size >= limit {
            DispatchQueue.global(qos: .userInitiated).async {
                self.finalizeRecording()
                let err = NSError(
                    domain: "com.example.cliprec",
                    code: 0,
                    userInfo: [NSLocalizedDescriptionKey: "5MB以下に収めるため自動停止し、写真フォルダへ保存しました"]
                )
                self.finishBroadcastWithError(err)
            }
        }
    }

    private func finalizeRecording() {
        var writerToFinish: AVAssetWriter?
        var finalURL: URL?
        var duration: Double = 0
        var w = 0
        var h = 0
        var id = ""

        writeQueue.sync {
            if self.finished { return }
            self.finished = true
            ClipRecConfig.isRecordingActive = false

            writerToFinish = self.assetWriter
            finalURL = self.outputURL
            w = self.videoWidth
            h = self.videoHeight
            id = self.recordingID
            if self.firstPTS.isValid && self.lastFramePTS.isValid {
                duration = max(0.0, CMTimeGetSeconds(CMTimeSubtract(self.lastFramePTS, self.firstPTS)))
            }
            if self.sessionStarted {
                self.videoInput?.markAsFinished()
                self.micAudioInput?.markAsFinished()
            }
            self.assetWriter = nil
            self.videoInput = nil
            self.micAudioInput = nil
        }

        guard let writer = writerToFinish, let rawURL = finalURL else { return }
        guard sessionStarted else {
            try? FileManager.default.removeItem(at: rawURL)
            return
        }

        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        _ = sem.wait(timeout: .now() + 12)

        guard FileManager.default.fileExists(atPath: rawURL.path) else { return }

        // 万が一上限（既定45MB）を超えていたら自動で再圧縮して 50MB 未満を絶対保証
        let safeURL = ClipRecStorage.ensureUnderLimitSync(url: rawURL, limitBytes: ClipRecConfig.maxSizeBytes)
        let bytes = (try? FileManager.default.attributesOfItem(atPath: safeURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard bytes > 0 else { return }

        // 写真フォルダの一番上へ自動保存（コピーは行わず省メモリ・高速に完結）
        let savedPhotos = ClipRecStorage.saveVideoToPhotosSync(url: safeURL, timeout: 12)

        let meta = RecordingMeta(
            id: id,
            fileName: safeURL.lastPathComponent,
            bytes: bytes,
            duration: duration,
            width: w,
            height: h,
            createdAt: Date(),
            savedToPhotos: savedPhotos
        )
        meta.saveAsLatest()
        ClipRecStorage.pruneOldRecordings(keep: 5)
        ClipRecStorage.sendFinishedNotification(meta: meta)
        ClipRecStorage.postDarwinDone()
    }
}
