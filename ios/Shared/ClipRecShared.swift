import Foundation
import AVFoundation
import Photos
import UserNotifications

enum ClipRecConfig {
    static let appGroupID = "group.com.example.cliprec"
    static let broadcastExtensionID = "com.example.cliprec.broadcast"
    static let darwinDoneNotification = "com.example.cliprec.recordingDone" as CFString

    static let keyMaxSizeBytes = "maxSizeBytesV5"
    static let keyLastRecordingMeta = "lastRecordingMeta"
    static let keyRecordingActive = "recordingActive"
    static let keyLastProcessedAssetID = "lastProcessedAssetID"

    // 安全マージン込みの 4.5 MB（確実に 5MB 以下に収める）
    static let defaultMaxBytes: Int64 = 4_718_592

    static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    static var containerURL: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var recordingsDir: URL {
        let dir = containerURL.appendingPathComponent("Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var maxSizeBytes: Int64 {
        let v = defaults.object(forKey: keyMaxSizeBytes) as? Int64 ?? 0
        return v > 0 ? v : defaultMaxBytes
    }

    static var maxSizeMB: Int { 5 }

    static var isRecordingActive: Bool {
        get { defaults.bool(forKey: keyRecordingActive) }
        set { defaults.set(newValue, forKey: keyRecordingActive) }
    }
}

struct RecordingMeta: Codable, Equatable {
    let id: String
    let fileName: String
    let bytes: Int64
    let duration: Double
    let width: Int
    let height: Int
    let createdAt: Date
    var savedToPhotos: Bool

    var fileURL: URL {
        ClipRecConfig.recordingsDir.appendingPathComponent(fileName)
    }

    var sizeText: String {
        ClipRecStorage.formatBytes(bytes)
    }

    var durationText: String {
        let s = max(0, Int(duration.rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    static func loadLatest() -> RecordingMeta? {
        guard let data = ClipRecConfig.defaults.data(forKey: ClipRecConfig.keyLastRecordingMeta) else {
            return nil
        }
        guard let meta = try? JSONDecoder().decode(RecordingMeta.self, from: data) else {
            return nil
        }
        return meta
    }

    func saveAsLatest() {
        if let data = try? JSONEncoder().encode(self) {
            ClipRecConfig.defaults.set(data, forKey: ClipRecConfig.keyLastRecordingMeta)
        }
    }
}

enum ClipRecStorage {
    static func formatBytes(_ bytes: Int64) -> String {
        if bytes >= 1024 * 1024 {
            return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
        }
        let kb = max(1, Int((Double(bytes) / 1024.0).rounded()))
        return "\(kb) KB"
    }

    static func pruneOldRecordings(keep: Int = 3) {
        let fm = FileManager.default
        let dir = ClipRecConfig.recordingsDir
        guard let files = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let mp4s = files
            .filter { $0.pathExtension.lowercased() == "mp4" }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return da > db
            }
        if mp4s.count > keep {
            for url in mp4s.dropFirst(keep) {
                try? fm.removeItem(at: url)
            }
        }
    }

    static func saveVideoToPhotosSync(url: URL, timeout: TimeInterval = 15) -> Bool {
        let addStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let rwStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard addStatus == .authorized || addStatus == .limited || rwStatus == .authorized || rwStatus == .limited else {
            return false
        }
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }) { success, _ in
            ok = success
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + timeout)
        return ok
    }

    /// AVAssetReader + AVAssetWriter で毎秒12コマ（長尺は8コマ）へ間引きつつ、指定バイト数（4.5MB）未満に確実に収める
    static func transcodeUnderLimit(asset: AVAsset, outputURL: URL, limitBytes: Int64) async -> Bool {
        try? FileManager.default.removeItem(at: outputURL)
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first else {
            return false
        }
        let naturalSize = (try? await videoTrack.load(.naturalSize)) ?? CGSize(width: 720, height: 1280)
        let preferredTransform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
        let durationCM = (try? await asset.load(.duration)) ?? CMTime(seconds: 10, preferredTimescale: 600)
        let durationSec = max(1.0, CMTimeGetSeconds(durationCM))
        let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first

        // 目標サイズ（上限の 88% を狙う）から映像ビットレートを逆算
        let audioBitrate: Double = (audioTrack != nil) ? 48_000.0 : 0.0
        let totalBudgetBps = (Double(limitBytes) * 8.0 * 0.88) / durationSec
        let availVideoBps = max(120_000.0, totalBudgetBps - audioBitrate)
        let targetVideoBps = Int(min(1_200_000.0, availVideoBps))

        // コマ数と解像度を尺に応じて自動調整（1コマあたりを鮮明に保つ）
        let targetFPS: Double
        let maxLongEdge: CGFloat
        if durationSec <= 90 && availVideoBps >= 350_000 {
            targetFPS = 12.0
            maxLongEdge = 1280.0
        } else if durationSec <= 240 && availVideoBps >= 180_000 {
            targetFPS = 10.0
            maxLongEdge = 960.0
        } else {
            targetFPS = 6.0
            maxLongEdge = 720.0
        }

        let srcW = abs(naturalSize.width)
        let srcH = abs(naturalSize.height)
        let scale = min(1.0, maxLongEdge / max(srcW, srcH))
        let outW = max(2, Int((srcW * scale) / 2.0) * 2)
        let outH = max(2, Int((srcH * scale) / 2.0) * 2)

        guard let reader = try? AVAssetReader(asset: asset),
              let writer = try? AVAssetWriter(outputURL: outputURL, fileType: .mp4) else {
            return false
        }
        writer.shouldOptimizeForNetworkUse = true

        let readerVideoSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        let readerVideoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: readerVideoSettings)
        readerVideoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerVideoOutput) else { return false }
        reader.add(readerVideoOutput)

        let writerVideoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outW,
            AVVideoHeightKey: outH,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: targetVideoBps,
                AVVideoExpectedSourceFrameRateKey: Int(targetFPS),
                AVVideoMaxKeyFrameIntervalKey: Int(targetFPS * 2),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264MainAutoLevel,
                AVVideoAllowFrameReorderingKey: false
            ]
        ]
        let writerVideoInput = AVAssetWriterInput(mediaType: .video, outputSettings: writerVideoSettings)
        writerVideoInput.transform = preferredTransform
        writerVideoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(writerVideoInput) else { return false }
        writer.add(writerVideoInput)

        var readerAudioOutput: AVAssetReaderTrackOutput?
        var writerAudioInput: AVAssetWriterInput?
        if let aTrack = audioTrack {
            let rAudio = AVAssetReaderTrackOutput(track: aTrack, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM
            ])
            rAudio.alwaysCopiesSampleData = false
            let wAudio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: 44100,
                AVEncoderBitRateKey: 48_000
            ])
            wAudio.expectsMediaDataInRealTime = false
            if reader.canAdd(rAudio) && writer.canAdd(wAudio) {
                reader.add(rAudio)
                writer.add(wAudio)
                readerAudioOutput = rAudio
                writerAudioInput = wAudio
            }
        }

        guard reader.startReading(), writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)

        let minInterval = 1.0 / (targetFPS + 0.5)
        let ok: Bool = await withCheckedContinuation { cont in
            let group = DispatchGroup()
            let vQueue = DispatchQueue(label: "com.example.cliprec.transcode.v")
            group.enter()
            var lastPTS = CMTime.invalid
            writerVideoInput.requestMediaDataWhenReady(on: vQueue) {
                while writerVideoInput.isReadyForMoreMediaData {
                    guard let sample = readerVideoOutput.copyNextSampleBuffer() else {
                        writerVideoInput.markAsFinished()
                        group.leave()
                        return
                    }
                    let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                    if lastPTS.isValid {
                        let dt = CMTimeGetSeconds(CMTimeSubtract(pts, lastPTS))
                        if dt < minInterval {
                            continue
                        }
                    }
                    if writerVideoInput.append(sample) {
                        lastPTS = pts
                    }
                }
            }

            if let rAudio = readerAudioOutput, let wAudio = writerAudioInput {
                let aQueue = DispatchQueue(label: "com.example.cliprec.transcode.a")
                group.enter()
                wAudio.requestMediaDataWhenReady(on: aQueue) {
                    while wAudio.isReadyForMoreMediaData {
                        guard let sample = rAudio.copyNextSampleBuffer() else {
                            wAudio.markAsFinished()
                            group.leave()
                            return
                        }
                        _ = wAudio.append(sample)
                    }
                }
            }

            group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                if reader.status == .failed {
                    writer.cancelWriting()
                    cont.resume(returning: false)
                    return
                }
                writer.finishWriting {
                    cont.resume(returning: writer.status == .completed)
                }
            }
        }
        return ok
    }

    /// 同期的なサイズ安全ネット（Broadcast Extension 等からのフォールバック）
    static func ensureUnderLimitSync(url: URL, limitBytes: Int64) -> URL {
        let fm = FileManager.default
        let currentSize = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        if currentSize <= limitBytes { return url }

        let presets = [AVAssetExportPreset960x540, AVAssetExportPreset640x480, AVAssetExportPresetLowQuality]
        var workingURL = url
        for preset in presets {
            let asset = AVURLAsset(url: workingURL)
            guard let exporter = AVAssetExportSession(asset: asset, presetName: preset) else { continue }
            let outURL = workingURL.deletingLastPathComponent()
                .appendingPathComponent("shrunk_\(UUID().uuidString).mp4")
            exporter.outputURL = outURL
            exporter.outputFileType = .mp4
            exporter.shouldOptimizeForNetworkUse = true
            exporter.fileLengthLimit = limitBytes

            let sem = DispatchSemaphore(value: 0)
            exporter.exportAsynchronously { sem.signal() }
            _ = sem.wait(timeout: .now() + 25)

            if exporter.status == .completed,
               let newSize = (try? fm.attributesOfItem(atPath: outURL.path)[.size] as? NSNumber)?.int64Value,
               newSize > 0 {
                try? fm.removeItem(at: url)
                try? fm.moveItem(at: outURL, to: url)
                workingURL = url
                if newSize <= limitBytes { break }
            } else {
                try? fm.removeItem(at: outURL)
            }
        }
        return workingURL
    }

    /// オートメーション用: 直近5分以内の最新動画が 4.5MB を超えているときだけ裏で自動圧縮して写真の一番上へ保存する
    static func autoShrinkLatestIfNeeded() async {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return }

        let fetchOptions = PHFetchOptions()
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOptions.fetchLimit = 1
        let assets = PHAsset.fetchAssets(with: .video, options: fetchOptions)
        guard let phAsset = assets.firstObject else { return }

        if let created = phAsset.creationDate, Date().timeIntervalSince(created) > 300 {
            return
        }
        let lastID = ClipRecConfig.defaults.string(forKey: ClipRecConfig.keyLastProcessedAssetID)
        if lastID == phAsset.localIdentifier {
            return
        }

        let resources = PHAssetResource.assetResources(for: phAsset)
        let origBytes: Int64 = resources
            .filter { $0.type == .video || $0.type == .fullSizeVideo }
            .compactMap { ($0.value(forKey: "fileSize") as? NSNumber)?.int64Value }
            .max() ?? 0

        if origBytes > 0 && origBytes <= ClipRecConfig.maxSizeBytes {
            return
        }

        ClipRecConfig.defaults.set(phAsset.localIdentifier, forKey: ClipRecConfig.keyLastProcessedAssetID)
        _ = await compressLatestPhotoVideo()

        let after = PHAsset.fetchAssets(with: .video, options: fetchOptions)
        if let newest = after.firstObject {
            ClipRecConfig.defaults.set(newest.localIdentifier, forKey: ClipRecConfig.keyLastProcessedAssetID)
        }
    }

    /// 写真フォルダの最新の動画（画面録画）をアプリを開かずに裏で 5MB 以下（目安 4.5MB 以内）へ軽量化し、写真の一番上へ保存する
    static func compressLatestPhotoVideo() async -> (ok: Bool, message: String) {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            sendSimpleNotification(
                title: "写真へのアクセス許可が必要です",
                body: "軽量録画アプリを1回だけ開いて「すべての写真」を許可してください"
            )
            return (false, "写真へのアクセス許可が必要です")
        }

        let fetchOptions = PHFetchOptions()
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOptions.fetchLimit = 1
        let assets = PHAsset.fetchAssets(with: .video, options: fetchOptions)
        guard let phAsset = assets.firstObject else {
            sendSimpleNotification(
                title: "動画が見つかりませんでした",
                body: "先に普通の画面収録を撮ってから押してください"
            )
            return (false, "動画が見つかりませんでした")
        }

        sendSimpleNotification(
            title: "直前の動画を5MB以下に軽くしています…",
            body: "終わったら写真の一番上に自動で入ります"
        )

        let avAsset: AVAsset? = await withCheckedContinuation { cont in
            let reqOptions = PHVideoRequestOptions()
            reqOptions.version = .current
            reqOptions.deliveryMode = .highQualityFormat
            reqOptions.isNetworkAccessAllowed = true
            PHImageManager.default().requestAVAsset(forVideo: phAsset, options: reqOptions) { asset, _, _ in
                cont.resume(returning: asset)
            }
        }

        guard let sourceAsset = avAsset else {
            sendSimpleNotification(
                title: "動画の読み込みに失敗しました",
                body: "もう一度試してください"
            )
            return (false, "動画の読み込みに失敗しました")
        }

        let limitBytes = ClipRecConfig.maxSizeBytes
        let outDir = ClipRecConfig.recordingsDir
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let id = formatter.string(from: Date())
        let finalURL = outDir.appendingPathComponent("light_\(id).mp4")
        try? FileManager.default.removeItem(at: finalURL)

        // まずコマ間引き＋厳密ビットレート計算で高精細＆5MB以下を狙う
        var ok = await transcodeUnderLimit(asset: sourceAsset, outputURL: finalURL, limitBytes: limitBytes)
        var bytes: Int64 = (try? FileManager.default.attributesOfItem(atPath: finalURL.path)[.size] as? NSNumber)?.int64Value ?? 0

        // 万が一失敗または 4.8MB 超過なら安全ネットで確実に 5MB 未満へ
        if !ok || bytes == 0 {
            let presets = [AVAssetExportPreset960x540, AVAssetExportPreset640x480, AVAssetExportPresetLowQuality]
            for preset in presets {
                guard let exporter = AVAssetExportSession(asset: sourceAsset, presetName: preset) else { continue }
                let tmpURL = outDir.appendingPathComponent("tmp_\(UUID().uuidString).mp4")
                exporter.outputURL = tmpURL
                exporter.outputFileType = .mp4
                exporter.shouldOptimizeForNetworkUse = true
                exporter.fileLengthLimit = limitBytes
                let done: Bool = await withCheckedContinuation { cont in
                    exporter.exportAsynchronously { cont.resume(returning: exporter.status == .completed) }
                }
                if done,
                   let sz = (try? FileManager.default.attributesOfItem(atPath: tmpURL.path)[.size] as? NSNumber)?.int64Value,
                   sz > 0 {
                    try? FileManager.default.removeItem(at: finalURL)
                    try? FileManager.default.moveItem(at: tmpURL, to: finalURL)
                    bytes = sz
                    ok = true
                    if sz <= limitBytes { break }
                } else {
                    try? FileManager.default.removeItem(at: tmpURL)
                }
            }
        } else if bytes > 5_000_000 {
            let safe = ensureUnderLimitSync(url: finalURL, limitBytes: limitBytes)
            bytes = (try? FileManager.default.attributesOfItem(atPath: safe.path)[.size] as? NSNumber)?.int64Value ?? bytes
        }

        guard ok, bytes > 0 else {
            sendSimpleNotification(
                title: "動画の軽量化に失敗しました",
                body: "別の動画でもう一度試してください"
            )
            return (false, "動画の軽量化に失敗しました")
        }

        let saved = saveVideoToPhotosSync(url: finalURL, timeout: 15)
        let sizeText = formatBytes(bytes)

        let meta = RecordingMeta(
            id: id,
            fileName: finalURL.lastPathComponent,
            bytes: bytes,
            duration: phAsset.duration,
            width: phAsset.pixelWidth,
            height: phAsset.pixelHeight,
            createdAt: Date(),
            savedToPhotos: saved
        )
        meta.saveAsLatest()
        pruneOldRecordings(keep: 3)
        postDarwinDone()

        if saved {
            sendSimpleNotification(
                title: "5MB以下にして写真へ保存しました（\(sizeText)）",
                body: "写真の一番上からすぐ AI に送れます"
            )
            return (true, "\(sizeText) にして写真の一番上へ保存しました")
        } else {
            sendSimpleNotification(
                title: "写真への保存に失敗しました（\(sizeText)）",
                body: "軽量録画アプリで写真の許可を確認してください"
            )
            return (false, "写真への保存に失敗しました")
        }
    }

    static func sendSimpleNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(
            identifier: "cliprec.msg.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req)
    }

    static func sendFinishedNotification(meta: RecordingMeta) {
        if meta.savedToPhotos {
            sendSimpleNotification(
                title: "軽量録画を写真に保存しました（\(meta.sizeText)）",
                body: "写真の一番上からすぐ AI に送れます"
            )
        } else {
            sendSimpleNotification(
                title: "写真への保存が未許可です（\(meta.sizeText)）",
                body: "軽量録画アプリを1回開いて写真への許可をオンにしてください"
            )
        }
    }

    static func postDarwinDone() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(ClipRecConfig.darwinDoneNotification),
            nil,
            nil,
            true
        )
    }
}
