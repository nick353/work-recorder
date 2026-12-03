import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Zero-dependency native macOS helper for Work Recorder:
//   1. `video-shrinker compress <input.mov> <output.mp4> [--max-mb 4.5] [--audio <voice.m4a>]`
//      Re-encodes a screen capture into an H.264/AAC MP4 under max-mb using AVAssetReader/AVAssetWriter.
//   2. `video-shrinker keyframes <input.mp4> <out_dir> [--max-frames 6]`
//      Extracts evenly spaced JPEG keyframes using AVAssetImageGenerator.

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

func fileSize(_ url: URL) -> Int64 {
    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
    return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
}

func evenInt(_ v: CGFloat) -> Int {
    let n = max(2, Int(round(v)))
    return (n / 2) * 2
}

func transcodeOnce(
    inputURL: URL,
    audioURL: URL?,
    outputURL: URL,
    maxWidth: CGFloat,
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

    // Optional audio source (separate voice.m4a or embedded audio track)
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
            AVVideoMaxKeyFrameIntervalKey: 30,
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

    if let aTrack = chosenAudioTrack {
        let aReader = try (separateAudioAsset != nil ? AVAssetReader(asset: separateAudioAsset!) : reader)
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

    group.enter()
    let vQueue = DispatchQueue(label: "workrec.video.encode")
    videoInput.requestMediaDataWhenReady(on: vQueue) {
        while videoInput.isReadyForMoreMediaData {
            if let sample = videoOutput.copyNextSampleBuffer() {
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
        aIn.requestMediaDataWhenReady(on: aQueue) {
            while aIn.isReadyForMoreMediaData {
                if let sample = aOut.copyNextSampleBuffer() {
                    if !aIn.append(sample) {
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
    let audioBps = (audioURL != nil || !asset.tracks(withMediaType: .audio).isEmpty) ? 48_000 : 0

    let passes: [(CGFloat, Double)] = [
        (1600, 0.85),
        (1080, 0.72),
        (720, 0.58)
    ]

    let outDir = outputURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

    var finalDur = dur
    var finalBytes: Int64 = 0

    for (maxW, safety) in passes {
        let totalBps = (Double(limitBytes) * 8.0 * safety) / dur
        let videoBps = max(120_000, min(3_000_000, Int(totalBps) - audioBps))
        finalDur = try transcodeOnce(
            inputURL: inputURL,
            audioURL: audioURL,
            outputURL: outputURL,
            maxWidth: maxW,
            videoBitrate: videoBps,
            audioBitrate: max(32_000, audioBps)
        )
        finalBytes = fileSize(outputURL)
        if finalBytes > 0 && finalBytes <= limitBytes {
            break
        }
    }

    print("OK\t\(outputURL.path)\t\(finalBytes)\t\(Int(round(finalDur)))")
}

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
                CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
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

@main
struct VideoShrinkerMain {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let cmd = args.first else {
            fputs("Usage: video-shrinker <compress|keyframes> ...\n", stderr)
            exit(2)
        }
        do {
            switch cmd {
            case "compress":
                try runCompress(args: Array(args.dropFirst()))
            case "keyframes":
                try runKeyframes(args: Array(args.dropFirst()))
            default:
                throw HelperError.usage("Unknown subcommand: \(cmd)")
            }
        } catch {
            fputs("Error: \(error)\n", stderr)
            exit(1)
        }
    }
}
