import Foundation
import ScreenCaptureKit
import AVFoundation
import CoreMedia

// 48kHz / 1ch / signed 16-bit little-endian PCM を逐次書き出すトラック管理
// 途中で異常終了しても直前までの音声が壊れず残る（全損防止）。
final class PcmTrackWriter {
    let name: String
    let path: String
    private let fileHandle: FileHandle
    private let targetFormat: AVAudioFormat
    private let queue: DispatchQueue
    private var converter: AVAudioConverter?
    private var lastInputFormat: AVAudioFormat?
    private var writtenFrames: Int64 = 0
    private var startUptime: TimeInterval = 0
    private var peakLevel: Int16 = 0
    private var callbackCount: Int = 0
    private let sampleRate: Double = 48000.0

    init(name: String, path: String) throws {
        self.name = name
        self.path = path
        FileManager.default.createFile(atPath: path, contents: nil, attributes: nil)
        guard let fh = FileHandle(forWritingAtPath: path) else {
            throw NSError(domain: "AudioCapture", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to open \(path)"])
        }
        self.fileHandle = fh
        self.targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000.0, channels: 1, interleaved: true)!
        self.queue = DispatchQueue(label: "workrecorder.pcm.\(name)")
    }

    func setStartUptime(_ t: TimeInterval) {
        queue.sync {
            self.startUptime = t
        }
    }

    func append(sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }
        let numSamples = CMSampleBufferGetNumSamples(sampleBuffer)
        if numSamples <= 0 { return }
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return
        }
        var asbd = asbdPtr.pointee
        guard let inputFormat = AVAudioFormat(streamDescription: &asbd) else { return }

        // CMSampleBuffer から AudioBufferList を安全に取り出す
        var blockBuffer: CMBlockBuffer?
        var bufferListSizeNeeded = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &bufferListSizeNeeded,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: nil
        )
        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: max(bufferListSizeNeeded, MemoryLayout<AudioBufferList>.size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPtr.deallocate() }
        let ablPtr = rawPtr.bindMemory(to: AudioBufferList.self, capacity: 1)

        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablPtr,
            bufferListSize: bufferListSizeNeeded,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return }

        guard let inPcm = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(numSamples)) else {
            return
        }
        inPcm.frameLength = AVAudioFrameCount(numSamples)

        let srcBuffers = UnsafeMutableAudioBufferListPointer(ablPtr)
        let dstBuffers = UnsafeMutableAudioBufferListPointer(inPcm.mutableAudioBufferList)
        let count = min(srcBuffers.count, dstBuffers.count)
        for i in 0..<count {
            if let sData = srcBuffers[i].mData, let dData = dstBuffers[i].mData {
                let copyBytes = min(Int(srcBuffers[i].mDataByteSize), Int(dstBuffers[i].mDataByteSize))
                memcpy(dData, sData, copyBytes)
                dstBuffers[i].mDataByteSize = UInt32(copyBytes)
            }
        }

        let now = ProcessInfo.processInfo.systemUptime
        queue.sync {
            self.writeConverted(inPcm: inPcm, inputFormat: inputFormat, now: now)
        }
    }

    private func writeConverted(inPcm: AVAudioPCMBuffer, inputFormat: AVAudioFormat, now: TimeInterval) {
        // startCapture() 完了前の先走りバッファを捨てて、sys と mic の頭を完全に揃える
        guard startUptime > 0 else { return }
        callbackCount += 1
        if lastInputFormat == nil || lastInputFormat != inputFormat {
            let conv = AVAudioConverter(from: inputFormat, to: targetFormat)
            conv?.downmix = true
            converter = conv
            lastInputFormat = inputFormat
            FileHandle.standardError.write(Data("[\(name)] format: \(Int(inputFormat.sampleRate))Hz \(inputFormat.channelCount)ch\n".utf8))
        }
        guard let conv = converter else { return }

        let ratio = targetFormat.sampleRate / inputFormat.sampleRate
        let outCap = AVAudioFrameCount(Double(inPcm.frameLength) * ratio) + 64
        guard let outPcm = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCap) else { return }

        var error: NSError?
        var provided = false
        let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return inPcm
        }
        conv.convert(to: outPcm, error: &error, withInputFrom: inputBlock)
        if let error = error {
            if callbackCount <= 3 {
                FileHandle.standardError.write(Data("[\(name)] convert err: \(error.localizedDescription)\n".utf8))
            }
            return
        }

        let outFrames = Int64(outPcm.frameLength)
        if outFrames <= 0 { return }

        // 基準時刻（systemUptime）に対する無音ギャップを埋めて音ズレを防ぐ
        let elapsed = max(0.0, now - startUptime)
        let expectedEnd = Int64(elapsed * sampleRate)
        let expectedStart = max(0, expectedEnd - outFrames)
        let gap = expectedStart - writtenFrames
        if gap > 4800 { // 0.1秒以上の無音区間があればゼロ埋め
            padSilence(frames: gap)
        }

        if let chData = outPcm.int16ChannelData?[0] {
            // ピーク音量を確認（デバッグ・無音判定用）
            var localPeak: Int32 = Int32(peakLevel)
            let n = Int(outFrames)
            var idx = 0
            while idx < n {
                let v = abs(Int32(chData[idx]))
                if v > localPeak { localPeak = v }
                idx += 8
            }
            peakLevel = Int16(min(Int32(Int16.max), localPeak))

            let byteCount = n * MemoryLayout<Int16>.size
            let data = Data(bytes: chData, count: byteCount)
            fileHandle.write(data)
            writtenFrames += outFrames
        }
    }

    private func padSilence(frames: Int64) {
        var remaining = frames
        let chunkFrames = 48000 // 1秒分 = 96KB
        let zeros = Data(count: chunkFrames * MemoryLayout<Int16>.size)
        while remaining > 0 {
            let n = Int(min(remaining, Int64(chunkFrames)))
            if n == chunkFrames {
                fileHandle.write(zeros)
            } else {
                fileHandle.write(Data(count: n * MemoryLayout<Int16>.size))
            }
            writtenFrames += Int64(n)
            remaining -= Int64(n)
        }
    }

    func finalize(endUptime: TimeInterval) -> (frames: Int64, peak: Int16, callbacks: Int) {
        return queue.sync {
            if startUptime > 0 && writtenFrames > 0 {
                let targetTotal = Int64(max(0.0, endUptime - startUptime) * sampleRate)
                let tailGap = targetTotal - writtenFrames
                if tailGap > 4800 {
                    padSilence(frames: tailGap)
                }
            }
            try? fileHandle.synchronize()
            try? fileHandle.close()
            return (writtenFrames, peakLevel, callbackCount)
        }
    }
}

@available(macOS 15.0, *)
final class AudioCaptureDelegate: NSObject, SCStreamOutput, SCStreamDelegate {
    let sysWriter: PcmTrackWriter
    let micWriter: PcmTrackWriter
    var onError: ((Error) -> Void)?

    init(sysWriter: PcmTrackWriter, micWriter: PcmTrackWriter) {
        self.sysWriter = sysWriter
        self.micWriter = micWriter
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .audio:
            sysWriter.append(sampleBuffer: sampleBuffer)
        case .microphone:
            micWriter.append(sampleBuffer: sampleBuffer)
        case .screen:
            break
        @unknown default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        FileHandle.standardError.write(Data("[stream] stopped with error: \(error.localizedDescription)\n".utf8))
        onError?(error)
    }
}

var shouldStop = false

func installSignalHandlers() {
    signal(SIGTERM) { _ in shouldStop = true }
    signal(SIGINT) { _ in shouldStop = true }
}

@main
struct AudioCaptureMain {
    static func main() async {
        installSignalHandlers()
        let args = CommandLine.arguments
        guard args.count >= 2 else {
            FileHandle.standardError.write(Data("Usage: audio-capture <output_dir> [--max-sec 10800]\n".utf8))
            exit(2)
        }
        let outDir = args[1]
        var maxSec = 10800.0
        if let idx = args.firstIndex(of: "--max-sec"), idx + 1 < args.count, let v = Double(args[idx + 1]) {
            maxSec = v
        }

        guard #available(macOS 15.0, *) else {
            FileHandle.standardError.write(Data("macOS 15.0 or later is required.\n".utf8))
            exit(1)
        }

        do {
            try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
            let sysPath = (outDir as NSString).appendingPathComponent("sys.pcm")
            let micPath = (outDir as NSString).appendingPathComponent("mic.pcm")
            let readyPath = (outDir as NSString).appendingPathComponent(".ready")
            let stopPath = (outDir as NSString).appendingPathComponent(".stop")

            let sysWriter = try PcmTrackWriter(name: "sys", path: sysPath)
            let micWriter = try PcmTrackWriter(name: "mic", path: micPath)

            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else {
                FileHandle.standardError.write(Data("No display found for ScreenCaptureKit.\n".utf8))
                exit(1)
            }

            let filter = SCContentFilter(display: display, excludingWindows: [])
            let cfg = SCStreamConfiguration()
            // 映像は極小・10秒に1コマにして CPU 負荷をほぼゼロにする
            cfg.width = 16
            cfg.height = 16
            cfg.minimumFrameInterval = CMTime(value: 10, timescale: 1)
            cfg.showsCursor = false
            cfg.capturesAudio = true
            cfg.excludesCurrentProcessAudio = false
            cfg.sampleRate = 48000
            cfg.channelCount = 2
            cfg.captureMicrophone = true

            let delegate = AudioCaptureDelegate(sysWriter: sysWriter, micWriter: micWriter)
            delegate.onError = { _ in shouldStop = true }

            let stream = SCStream(filter: filter, configuration: cfg, delegate: delegate)
            let audioQ = DispatchQueue(label: "workrecorder.sck.audio")
            let micQ = DispatchQueue(label: "workrecorder.sck.mic")
            let screenQ = DispatchQueue(label: "workrecorder.sck.screen")
            try stream.addStreamOutput(delegate, type: .screen, sampleHandlerQueue: screenQ)
            try stream.addStreamOutput(delegate, type: .audio, sampleHandlerQueue: audioQ)
            try stream.addStreamOutput(delegate, type: .microphone, sampleHandlerQueue: micQ)

            try await stream.startCapture()
            let startTime = ProcessInfo.processInfo.systemUptime
            sysWriter.setStartUptime(startTime)
            micWriter.setStartUptime(startTime)

            FileManager.default.createFile(atPath: readyPath, contents: Data("ready\n".utf8))
            FileHandle.standardError.write(Data("[capture] started\n".utf8))

            while !shouldStop {
                if FileManager.default.fileExists(atPath: stopPath) {
                    break
                }
                if ProcessInfo.processInfo.systemUptime - startTime >= maxSec {
                    FileHandle.standardError.write(Data("[capture] reached max-sec\n".utf8))
                    break
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }

            let endTime = ProcessInfo.processInfo.systemUptime
            try? await stream.stopCapture()

            let sysStat = sysWriter.finalize(endUptime: endTime)
            let micStat = micWriter.finalize(endUptime: endTime)
            let elapsed = endTime - startTime
            let meta = String(
                format: "{\"elapsed\":%.2f,\"sys_frames\":%lld,\"sys_peak\":%d,\"sys_cb\":%d,\"mic_frames\":%lld,\"mic_peak\":%d,\"mic_cb\":%d}\n",
                elapsed, sysStat.frames, sysStat.peak, sysStat.callbacks, micStat.frames, micStat.peak, micStat.callbacks
            )
            try? meta.write(toFile: (outDir as NSString).appendingPathComponent("capture_meta.json"), atomically: true, encoding: .utf8)
            FileHandle.standardError.write(Data("[capture] done \(meta)".utf8))
            try? FileManager.default.removeItem(atPath: stopPath)
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("[capture] error: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
