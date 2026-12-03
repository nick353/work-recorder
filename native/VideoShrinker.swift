import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Zero-dependency native macOS media helper for Work Recorder:
//   1. `video-shrinker compress <input.mov> <output.mp4> [--max-mb 4.5] [--audio <voice.m4a>]`
//      Re-encodes a screen capture into an H.264/AAC MP4 under max-mb using AVAssetReader/AVAssetWriter,
//      with adaptive FPS decimation and audio sync trimming.
//   2. `video-shrinker keyframes <input.mp4> <out_dir> [--max-frames 6]`
//      Extracts evenly spaced JPEG keyframes using AVAssetImageGenerator.
//   3. `video-shrinker record-mic <output.m4a> <stop_file> [--max-sec 10800]`
//      Records default microphone to AAC .m4a using AVAudioRecorder until stop_file appears or SIGTERM.
//   4. `video-shrinker mix-audio <out_base> [--sys sys.pcm] [--mic mic.pcm] [--max-mb 9.5] [--bitrate 24]`
//      High-speed streaming mixer for 48kHz s16le mono PCM tracks -> AAC .m4a (with automatic splitting).

enum HelperError: Error, CustomStringConvertible {
    case usage(String)
    case runtime(String)

    var description: String {
        switch self {
        case .usage(let s): return s
        case .runtime(let s): return s
        }
    }
}

private var gStopRequested = false

func fileSize(_ url: URL) -> Int64 {
    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
    return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
}

func evenInt(_ v: CGFloat) -> Int {
    let n = max(2, Int(round(v)))
    return (n / 2) * 2
}

// MARK: - 1. Video Compression (with FPS decimation & audio sync)

func transcodeOnce(
    inputURL: URL,
    audioURL: URL?,
    outputURL: URL,
    maxWidth: CGFloat,
    maxFps: Double,
    videoBitrate: Int,
    audioBitrate: Int
) throws -> Double {
    let fm = FileManager.default
    if fm.fileExists(atPath: outputURL.path) {
        try fm.removeItem(at: outputURL)
    }

    let videoAsset = AVURLAsset(url: inputURL)
    let durationSec = max(0.2, CMTimeGetSeconds(videoAsset.duration))
    guard let videoTrack = videoAsset.tracks(withMediaType: .video).first else {
        throw HelperError.runtime("No video track in \(inputURL.path)")
    }

    let nat = videoTrack.naturalSize.applying(videoTrack.preferredTransform)
    let srcW = max(16.0, abs(nat.width))
    let srcH = max(16.0, abs(nat.height))
    let scale = min(1.0, maxWidth / srcW)
    let outW = evenInt(srcW * scale)
    let outH = evenInt(srcH * scale)

    let reader = try AVAssetReader(asset: videoAsset)
    let videoReaderSettings: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ]
    let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: videoReaderSettings)
    videoOutput.alwaysCopiesSampleData = false
    guard reader.canAdd(videoOutput) else {
        throw HelperError.runtime("Cannot attach video reader output")
    }
    reader.add(videoOutput)

    var audioReader: AVAssetReader?
    var audioOutput: AVAssetReaderTrackOutput?
    var audioInput: AVAssetWriterInput?

    let chosenAudioTrack: AVAssetTrack?
    var separateAudioAsset: AVURLAsset?
    if let aURL = audioURL, fm.fileExists(atPath: aURL.path) {
        let aAsset = AVURLAsset(url: aURL)
        separateAudioAsset = aAsset
        chosenAudioTrack = aAsset.tracks(withMediaType: .audio).first
    } else {
        chosenAudioTrack = videoAsset.tracks(withMediaType: .audio).first
    }

    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
    writer.shouldOptimizeForNetworkUse = true

    let videoWriterSettings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: outW,
        AVVideoHeightKey: outH,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: videoBitrate,
            AVVideoMaxKeyFrameIntervalKey: max(10, Int(round(maxFps * 2.0))),
            AVVideoProfileLevelKey: AVVideoProfileLevelH264MainAutoLevel,
            AVVideoAllowFrameReorderingKey: false
        ]
    ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoWriterSettings)
    videoInput.expectsMediaDataInRealTime = false
    guard writer.canAdd(videoInput) else {
        throw HelperError.runtime("Cannot attach video writer input")
    }
    writer.add(videoInput)

    var audioTrimOffset: Double = 0.0
    if let aTrack = chosenAudioTrack {
        let aReader = try (separateAudioAsset != nil ? AVAssetReader(asset: separateAudioAsset!) : reader)
        if let sep = separateAudioAsset {
            let aDur = CMTimeGetSeconds(sep.duration)
            if aDur.isFinite && aDur > durationSec + 0.05 {
                audioTrimOffset = aDur - durationSec
                let startT = CMTime(seconds: audioTrimOffset, preferredTimescale: 600)
                let lenT = CMTime(seconds: durationSec, preferredTimescale: 600)
                aReader.timeRange = CMTimeRange(start: startT, duration: lenT)
            }
        }
        let aReadSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let aOut = AVAssetReaderTrackOutput(track: aTrack, outputSettings: aReadSettings)
        aOut.alwaysCopiesSampleData = false
        if aReader.canAdd(aOut) {
            aReader.add(aOut)
            let aWriteSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: audioBitrate
            ]
            let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: aWriteSettings)
            aIn.expectsMediaDataInRealTime = false
            if writer.canAdd(aIn) {
                writer.add(aIn)
                audioReader = aReader
                audioOutput = aOut
                audioInput = aIn
            }
        }
    }

    guard writer.startWriting() else {
        throw HelperError.runtime("Writer start failed: \(writer.error?.localizedDescription ?? "unknown")")
    }
    writer.startSession(atSourceTime: .zero)

    guard reader.startReading() else {
        throw HelperError.runtime("Video reader start failed: \(reader.error?.localizedDescription ?? "unknown")")
    }
    if let aReader = audioReader, aReader !== reader {
        _ = aReader.startReading()
    }

    let group = DispatchGroup()
    let minFrameInterval = maxFps > 0 ? (1.0 / maxFps) : 0.0

    group.enter()
    let vQueue = DispatchQueue(label: "workrec.video.encode")
    var lastWrittenPts: Double = -1e9
    videoInput.requestMediaDataWhenReady(on: vQueue) {
        while videoInput.isReadyForMoreMediaData {
            if let sample = videoOutput.copyNextSampleBuffer() {
                let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
                if minFrameInterval > 0 && pts.isFinite && (pts - lastWrittenPts) < (minFrameInterval * 0.92) {
                    continue
                }
                if pts.isFinite { lastWrittenPts = pts }
                if !videoInput.append(sample) {
                    videoInput.markAsFinished()
                    group.leave()
                    return
                }
            } else {
                videoInput.markAsFinished()
                group.leave()
                return
            }
        }
    }

    if let aOut = audioOutput, let aIn = audioInput {
        group.enter()
        let aQueue = DispatchQueue(label: "workrec.audio.encode")
        let shiftCM = audioTrimOffset > 0.01 ? CMTime(seconds: -audioTrimOffset, preferredTimescale: 600) : .zero
        aIn.requestMediaDataWhenReady(on: aQueue) {
            while aIn.isReadyForMoreMediaData {
                if let sample = aOut.copyNextSampleBuffer() {
                    var toAppend = sample
                    if audioTrimOffset > 0.01 {
                        var count: CMItemCount = 0
                        CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
                        if count > 0 {
                            var timings = Array(repeating: CMSampleTimingInfo(), count: count)
                            CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: count, arrayToFill: &timings, entriesNeededOut: &count)
                            for idx in 0..<count {
                                timings[idx].presentationTimeStamp = CMTimeMaximum(.zero, CMTimeAdd(timings[idx].presentationTimeStamp, shiftCM))
                                if timings[idx].decodeTimeStamp.isValid {
                                    timings[idx].decodeTimeStamp = CMTimeMaximum(.zero, CMTimeAdd(timings[idx].decodeTimeStamp, shiftCM))
                                }
                            }
                            var shifted: CMSampleBuffer?
                            if CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sample, sampleTimingEntryCount: count, sampleTimingArray: &timings, sampleBufferOut: &shifted) == noErr,
                               let s = shifted {
                                toAppend = s
                            }
                        }
                    }
                    if !aIn.append(toAppend) {
                        aIn.markAsFinished()
                        group.leave()
                        return
                    }
                } else {
                    aIn.markAsFinished()
                    group.leave()
                    return
                }
            }
        }
    }

    group.wait()

    let finSem = DispatchSemaphore(value: 0)
    writer.finishWriting { finSem.signal() }
    finSem.wait()

    if writer.status != .completed {
        throw HelperError.runtime("Writer did not complete: \(writer.error?.localizedDescription ?? "unknown")")
    }
    return durationSec
}

func runCompress(args: [String]) throws {
    guard args.count >= 2 else {
        throw HelperError.usage("Usage: video-shrinker compress <input.mov> <output.mp4> [--max-mb 4.5] [--audio voice.m4a]")
    }
    let inputURL = URL(fileURLWithPath: args[0])
    let outputURL = URL(fileURLWithPath: args[1])
    var maxMB = 4.5
    var audioURL: URL?

    var i = 2
    while i < args.count {
        switch args[i] {
        case "--max-mb":
            if i + 1 < args.count, let v = Double(args[i + 1]) { maxMB = max(0.5, v); i += 2 } else { i += 1 }
        case "--audio":
            if i + 1 < args.count { audioURL = URL(fileURLWithPath: args[i + 1]); i += 2 } else { i += 1 }
        default:
            i += 1
        }
    }

    let asset = AVURLAsset(url: inputURL)
    let dur = max(0.5, CMTimeGetSeconds(asset.duration))
    let limitBytes = Int64(maxMB * 1024.0 * 1024.0)
    let hasAudio = (audioURL != nil || !asset.tracks(withMediaType: .audio).isEmpty)
    let audioBps = hasAudio ? (dur > 1800 ? 32_000 : 48_000) : 0

    let passes: [(CGFloat, Double, Double)] = [
        (1600, 15.0, 0.85),
        (1080, 10.0, 0.72),
        (720, 6.0, 0.58),
        (640, 4.0, 0.48)
    ]

    let outDir = outputURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

    var finalDur = dur
    var finalBytes: Int64 = 0

    for (maxW, maxFps, safety) in passes {
        let totalBps = (Double(limitBytes) * 8.0 * safety) / dur
        let videoBps = max(64_000, min(3_000_000, Int(totalBps) - audioBps))
        finalDur = try transcodeOnce(
            inputURL: inputURL,
            audioURL: audioURL,
            outputURL: outputURL,
            maxWidth: maxW,
            maxFps: maxFps,
            videoBitrate: videoBps,
            audioBitrate: max(24_000, audioBps)
        )
        finalBytes = fileSize(outputURL)
        if finalBytes > 0 && finalBytes <= limitBytes {
            break
        }
    }

    print("OK\t\(outputURL.path)\t\(finalBytes)\t\(Int(round(finalDur)))")
}

// MARK: - 2. Keyframe Extraction

func runKeyframes(args: [String]) throws {
    guard args.count >= 2 else {
        throw HelperError.usage("Usage: video-shrinker keyframes <input.mp4> <out_dir> [--max-frames 6]")
    }
    let inputURL = URL(fileURLWithPath: args[0])
    let outDir = URL(fileURLWithPath: args[1], isDirectory: true)
    var maxFrames = 6

    var i = 2
    while i < args.count {
        if args[i] == "--max-frames", i + 1 < args.count, let v = Int(args[i + 1]) {
            maxFrames = max(1, min(16, v))
            i += 2
        } else {
            i += 1
        }
    }

    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let asset = AVURLAsset(url: inputURL)
    let duration = max(0.2, CMTimeGetSeconds(asset.duration))
    let gen = AVAssetImageGenerator(asset: asset)
    gen.appliesPreferredTrackTransform = true
    gen.maximumSize = CGSize(width: 1280, height: 1280)
    gen.requestedTimeToleranceBefore = CMTime(seconds: 0.3, preferredTimescale: 600)
    gen.requestedTimeToleranceAfter = CMTime(seconds: 0.3, preferredTimescale: 600)

    var saved: [String] = []
    let count = max(1, maxFrames)
    for idx in 0..<count {
        let frac = count == 1 ? 0.5 : (Double(idx) / Double(count - 1)) * 0.94 + 0.03
        let sec = min(max(0.0, duration * frac), max(0.0, duration - 0.05))
        let cm = CMTime(seconds: sec, preferredTimescale: 600)
        if let cg = try? gen.copyCGImage(at: cm, actualTime: nil) {
            let fileURL = outDir.appendingPathComponent(String(format: "frame_%02d.jpg", idx + 1))
            if let dest = CGImageDestinationCreateWithURL(fileURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
                if CGImageDestinationFinalize(dest) {
                    saved.append(fileURL.path)
                }
            }
        }
    }

    let payload: [String: Any] = [
        "recording": inputURL.path,
        "duration_sec": (duration * 100).rounded() / 100,
        "output_dir": outDir.path,
        "frames": saved
    ]
    let data = try JSONSerialization.data(withJSONObject: payload, options: [])
    if let json = String(data: data, encoding: .utf8) {
        print(json)
    }
}

// MARK: - 3. Native Microphone Recording (zero-dependency voice capture)

func runRecordMic(args: [String]) throws {
    guard args.count >= 2 else {
        throw HelperError.usage("Usage: video-shrinker record-mic <output.m4a> <stop_file> [--max-sec 10800]")
    }
    let outURL = URL(fileURLWithPath: args[0])
    let stopPath = args[1]
    var maxSec = 10800.0
    if let idx = args.firstIndex(of: "--max-sec"), idx + 1 < args.count, let v = Double(args[idx + 1]) {
        maxSec = max(1.0, v)
    }

    signal(SIGTERM) { _ in gStopRequested = true }
    signal(SIGINT) { _ in gStopRequested = true }

    try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let settings: [String: Any] = [
        AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
        AVSampleRateKey: 44100,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 64_000,
        AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
    ]
    let recorder = try AVAudioRecorder(url: outURL, settings: settings)
    guard recorder.prepareToRecord(), recorder.record() else {
        throw HelperError.runtime("Failed to start microphone recording (check Microphone permission)")
    }

    let start = ProcessInfo.processInfo.systemUptime
    while !gStopRequested {
        if FileManager.default.fileExists(atPath: stopPath) { break }
        if ProcessInfo.processInfo.systemUptime - start >= maxSec { break }
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.1))
    }
    recorder.stop()
}

// MARK: - 4. High-speed Streaming PCM Audio Mixer + Auto-Split (<10MB AAC .m4a)

private func scanPcmPeak(path: String) -> (samples: Int, peak: Int32) {
    guard let fh = FileHandle(forReadingAtPath: path) else { return (0, 0) }
    defer { try? fh.close() }
    let chunkBytes = 48_000 * 2 * 4 // 4 seconds per read
    var totalSamples = 0
    var maxPeak: Int32 = 0
    while true {
        let data = fh.readData(ofLength: chunkBytes)
        if data.isEmpty { break }
        let sampleCount = data.count / 2
        totalSamples += sampleCount
        data.withUnsafeBytes { raw in
            let ptr = raw.bindMemory(to: Int16.self)
            for idx in 0..<sampleCount {
                let v = abs(Int32(Int16(littleEndian: ptr[idx])))
                if v > maxPeak { maxPeak = v }
            }
        }
    }
    return (totalSamples, maxPeak)
}

private func writeWavHeader(to fh: FileHandle, numSamples: UInt32, sampleRate: UInt32 = 48000) {
    let dataSize = numSamples * 2
    let riffSize = 36 + dataSize
    var hdr = Data()
    func appendLE32(_ v: UInt32) { var x = v.littleEndian; hdr.append(Data(bytes: &x, count: 4)) }
    func appendLE16(_ v: UInt16) { var x = v.littleEndian; hdr.append(Data(bytes: &x, count: 2)) }
    hdr.append(contentsOf: "RIFF".utf8)
    appendLE32(riffSize)
    hdr.append(contentsOf: "WAVE".utf8)
    hdr.append(contentsOf: "fmt ".utf8)
    appendLE32(16)
    appendLE16(1) // PCM
    appendLE16(1) // mono
    appendLE32(sampleRate)
    appendLE32(sampleRate * 2)
    appendLE16(2)
    appendLE16(16)
    hdr.append(contentsOf: "data".utf8)
    appendLE32(dataSize)
    fh.write(hdr)
}

private func encodeWavToM4a(wavPath: String, m4aPath: String, bitrateBps: Int) throws {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
    proc.arguments = ["-f", "m4af", "-d", "aac", "-c", "1", "-b", "\(bitrateBps)", wavPath, m4aPath]
    try proc.run()
    proc.waitUntilExit()
    guard proc.terminationStatus == 0 else {
        throw HelperError.runtime("afconvert failed with exit code \(proc.terminationStatus)")
    }
}

func runMixAudio(args: [String]) throws {
    guard !args.isEmpty else {
        throw HelperError.usage("Usage: video-shrinker mix-audio <out_base> [--sys sys.pcm] [--mic mic.pcm] [--max-mb 9.5] [--bitrate 24]")
    }
    var outBase = args[0]
    if outBase.hasSuffix(".mp3") { outBase = String(outBase.dropLast(4)) }
    if outBase.hasSuffix(".m4a") { outBase = String(outBase.dropLast(4)) }
    var sysPath: String?
    var micPath: String?
    var maxMB = 9.5
    var bitrateKbps = 24

    var i = 1
    while i < args.count {
        switch args[i] {
        case "--sys":
            if i + 1 < args.count { sysPath = args[i + 1]; i += 2 } else { i += 1 }
        case "--mic":
            if i + 1 < args.count { micPath = args[i + 1]; i += 2 } else { i += 1 }
        case "--max-mb":
            if i + 1 < args.count, let v = Double(args[i + 1]) { maxMB = max(0.5, v); i += 2 } else { i += 1 }
        case "--bitrate":
            if i + 1 < args.count, let v = Int(args[i + 1]) { bitrateKbps = max(16, v); i += 2 } else { i += 1 }
        default:
            i += 1
        }
    }

    let fm = FileManager.default
    let validSys = (sysPath != nil && fm.fileExists(atPath: sysPath!)) ? sysPath : nil
    let validMic = (micPath != nil && fm.fileExists(atPath: micPath!)) ? micPath : nil
    guard validSys != nil || validMic != nil else {
        throw HelperError.runtime("No input PCM tracks found")
    }

    let (sysSamples, sysPeak) = validSys.map(scanPcmPeak) ?? (0, 0)
    let (micSamples, micPeak) = validMic.map(scanPcmPeak) ?? (0, 0)
    let totalSamples = max(sysSamples, micSamples)
    guard totalSamples > 0 else {
        throw HelperError.runtime("Input PCM tracks are empty")
    }

    let sysGain: Double = sysPeak > 0 ? min(4.0, 22000.0 / Double(sysPeak)) : 0.0
    let micGain: Double = micPeak > 0 ? min(4.0, 22000.0 / Double(micPeak)) : 0.0

    let aacBps = max(24_000, bitrateKbps * 1000)
    let limitBytes = maxMB * 1024.0 * 1024.0
    let estBytesPerSec = Double(aacBps) / 8.0 * 1.08
    let maxSegSec = max(10, Int((limitBytes * 0.90) / max(1.0, estBytesPerSec)))
    let maxSegSamples = maxSegSec * 48_000
    let partCount = max(1, (totalSamples + maxSegSamples - 1) / maxSegSamples)

    let outDirURL = URL(fileURLWithPath: outBase).deletingLastPathComponent()
    try fm.createDirectory(at: outDirURL, withIntermediateDirectories: true)

    let tmpWavDir = fm.temporaryDirectory.appendingPathComponent("workrec-mix-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: tmpWavDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmpWavDir) }

    let sysFH = validSys.flatMap { FileHandle(forReadingAtPath: $0) }
    let micFH = validMic.flatMap { FileHandle(forReadingAtPath: $0) }
    defer {
        try? sysFH?.close()
        try? micFH?.close()
    }

    var firstOutPath = ""
    var firstOutBytes: Int64 = 0
    var remaining = totalSamples
    let blockSamples = 48_000 // 1 second chunks

    for partIdx in 1...partCount {
        let segSamples = min(remaining, maxSegSamples)
        remaining -= segSamples
        let wavURL = tmpWavDir.appendingPathComponent("part_\(partIdx).wav")
        fm.createFile(atPath: wavURL.path, contents: nil)
        guard let wfh = FileHandle(forWritingAtPath: wavURL.path) else {
            throw HelperError.runtime("Failed to create temp WAV")
        }
        writeWavHeader(to: wfh, numSamples: UInt32(segSamples))

        var segLeft = segSamples
        while segLeft > 0 {
            let n = min(segLeft, blockSamples)
            segLeft -= n
            let sData = sysFH?.readData(ofLength: n * 2) ?? Data()
            let mData = micFH?.readData(ofLength: n * 2) ?? Data()
            var outBuf = [Int16](repeating: 0, count: n)
            sData.withUnsafeBytes { sRaw in
                mData.withUnsafeBytes { mRaw in
                    let sPtr = sRaw.bindMemory(to: Int16.self)
                    let mPtr = mRaw.bindMemory(to: Int16.self)
                    let sLen = sData.count / 2
                    let mLen = mData.count / 2
                    for k in 0..<n {
                        let sv = k < sLen ? Double(Int16(littleEndian: sPtr[k])) * sysGain : 0.0
                        let mv = k < mLen ? Double(Int16(littleEndian: mPtr[k])) * micGain : 0.0
                        var v = sv + mv
                        if abs(v) > 28000.0 {
                            v = (v >= 0 ? 1.0 : -1.0) * (28000.0 + (abs(v) - 28000.0) * 0.25)
                        }
                        let clamped = max(-32767.0, min(32767.0, v))
                        outBuf[k] = Int16(clamped).littleEndian
                    }
                }
            }
            outBuf.withUnsafeBytes { raw in
                wfh.write(Data(raw))
            }
        }
        try? wfh.close()

        let destPath = partCount == 1 ? "\(outBase).m4a" : "\(outBase)_part\(partIdx).m4a"
        try encodeWavToM4a(wavPath: wavURL.path, m4aPath: destPath, bitrateBps: aacBps)
        if partIdx == 1 {
            firstOutPath = destPath
            firstOutBytes = fileSize(URL(fileURLWithPath: destPath))
        }
    }

    let totalDur = max(1, Int(round(Double(totalSamples) / 48000.0)))
    print("OK\t\(firstOutPath)\t\(firstOutBytes)\t\(totalDur)\t\(partCount)")
}

// MARK: - CLI Entry

@main
struct VideoShrinkerMain {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let cmd = args.first else {
            fputs("Usage: video-shrinker <compress|keyframes|record-mic|mix-audio> ...\n", stderr)
            exit(2)
        }
        do {
            switch cmd {
            case "compress":
                try runCompress(args: Array(args.dropFirst()))
            case "keyframes":
                try runKeyframes(args: Array(args.dropFirst()))
            case "record-mic":
                try runRecordMic(args: Array(args.dropFirst()))
            case "mix-audio":
                try runMixAudio(args: Array(args.dropFirst()))
            default:
                throw HelperError.usage("Unknown subcommand: \(cmd)")
            }
        } catch {
            fputs("Error: \(error)\n", stderr)
            exit(1)
        }
    }
}
