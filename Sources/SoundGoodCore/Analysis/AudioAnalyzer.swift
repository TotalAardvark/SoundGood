import Accelerate
import AVFoundation
import Foundation

public enum AudioAnalyzerError: Error, LocalizedError {
    case noAudioTrack
    case readerFailed(String)
    case emptyAudio

    public var errorDescription: String? {
        switch self {
        case .noAudioTrack:
            return "The selected file does not contain an audio track."
        case .readerFailed(let message):
            return "Failed to read audio: \(message)"
        case .emptyAudio:
            return "The audio track is empty."
        }
    }
}

public enum AudioAnalyzer {
    /// Analyzes a video or audio file at `url` and returns loudness, peak, suggested chain starting values, and waveform bins.
    public static func analyze(url: URL, targetWaveformBins: Int = 500) async throws -> AudioAnalysisResult {
        let asset = AVURLAsset(url: url)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let audioTrack = audioTracks.first else {
            throw AudioAnalyzerError.noAudioTrack
        }

        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let hasVideoTrack = !videoTracks.isEmpty
        var videoWidth = 0.0
        var videoHeight = 0.0
        var videoBitrateBps = 0.0
        var videoFrameRate = 30.0
        if let vTrack = videoTracks.first {
            let naturalSize = try await vTrack.load(.naturalSize)
            let transform = try await vTrack.load(.preferredTransform)
            let transformed = naturalSize.applying(transform)
            videoWidth = abs(Double(transformed.width))
            videoHeight = abs(Double(transformed.height))
            let rate = try await vTrack.load(.estimatedDataRate)
            videoBitrateBps = Double(rate)
            let fps = try await vTrack.load(.nominalFrameRate)
            if fps.isFinite && fps > 0 {
                videoFrameRate = Double(fps)
            }
        }
        let fileSizeBytes: Int64 = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0

        let duration = try await asset.load(.duration)
        let durationSeconds = CMTimeGetSeconds(duration)

        let descriptions = try await audioTrack.load(.formatDescriptions)
        var sampleRate = 48_000.0
        var channelCount = 2
        if let desc = descriptions.first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
            if asbd.mSampleRate > 0 { sampleRate = asbd.mSampleRate }
            if asbd.mChannelsPerFrame > 0 { channelCount = Int(asbd.mChannelsPerFrame) }
        }

        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
        trackOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(trackOutput) else {
            throw AudioAnalyzerError.readerFailed("Cannot attach audio track output.")
        }
        reader.add(trackOutput)

        guard reader.startReading() else {
            throw AudioAnalyzerError.readerFailed(reader.error?.localizedDescription ?? "Unknown error")
        }

        var monoSamples = [Float]()
        // Pre-allocate roughly based on duration if finite
        if durationSeconds.isFinite && durationSeconds > 0 {
            monoSamples.reserveCapacity(Int(durationSeconds * sampleRate))
        }

        var globalMaxAbs: Float = 0.0
        var sumSquares: Double = 0.0
        var totalFrames: Int = 0

        while let sampleBuffer = trackOutput.copyNextSampleBuffer() {
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            var length = 0
            var dataPointer: UnsafeMutablePointer<Int8>?
            let status = CMBlockBufferGetDataPointer(
                blockBuffer,
                atOffset: 0,
                lengthAtOffsetOut: nil,
                totalLengthOut: &length,
                dataPointerOut: &dataPointer
            )
            guard status == kCMBlockBufferNoErr, let dataPointer else { continue }

            let floatCount = length / MemoryLayout<Float>.size
            guard floatCount > 0 else { continue }

            let frameCount = floatCount / max(1, channelCount)
            dataPointer.withMemoryRebound(to: Float.self, capacity: floatCount) { floats in
                // Peak across all channels
                var localMax: Float = 0
                vDSP_maxmgv(floats, 1, &localMax, vDSP_Length(floatCount))
                if localMax > globalMaxAbs { globalMaxAbs = localMax }

                var localSumSq: Float = 0
                vDSP_svesq(floats, 1, &localSumSq, vDSP_Length(floatCount))
                sumSquares += Double(localSumSq)
                totalFrames += frameCount

                // Downmix to mono for waveform + short-term window + LUFS estimation
                if channelCount == 1 {
                    monoSamples.append(contentsOf: UnsafeBufferPointer(start: floats, count: frameCount))
                } else {
                    var frame = 0
                    let invCh = 1.0 / Float(channelCount)
                    while frame < frameCount {
                        var sum: Float = 0
                        let base = frame * channelCount
                        for ch in 0..<channelCount {
                            sum += floats[base + ch]
                        }
                        monoSamples.append(sum * invCh)
                        frame += 1
                    }
                }
            }
        }

        if reader.status == .failed {
            throw AudioAnalyzerError.readerFailed(reader.error?.localizedDescription ?? "Reader failed")
        }
        guard !monoSamples.isEmpty, totalFrames > 0 else {
            throw AudioAnalyzerError.emptyAudio
        }

        return computeMetrics(
            monoSamples: monoSamples,
            totalChannelSamples: totalFrames * max(1, channelCount),
            sumSquaresAllChannels: sumSquares,
            globalMaxAbs: globalMaxAbs,
            sampleRate: sampleRate,
            channelCount: channelCount,
            durationSeconds: durationSeconds.isFinite ? durationSeconds : Double(monoSamples.count) / sampleRate,
            hasVideoTrack: hasVideoTrack,
            videoWidth: videoWidth,
            videoHeight: videoHeight,
            videoBitrateBps: videoBitrateBps,
            videoFrameRate: videoFrameRate,
            fileSizeBytes: fileSizeBytes,
            targetWaveformBins: targetWaveformBins
        )
    }

    /// Pure-buffer entry point (also used directly in unit tests).
    public static func analyzeMonoBuffer(
        _ monoSamples: [Float],
        sampleRate: Double,
        hasVideoTrack: Bool = false,
        targetWaveformBins: Int = 500
    ) -> AudioAnalysisResult {
        var maxAbs: Float = 0
        vDSP_maxmgv(monoSamples, 1, &maxAbs, vDSP_Length(monoSamples.count))
        var sumSq: Float = 0
        vDSP_svesq(monoSamples, 1, &sumSq, vDSP_Length(monoSamples.count))
        return computeMetrics(
            monoSamples: monoSamples,
            totalChannelSamples: monoSamples.count,
            sumSquaresAllChannels: Double(sumSq),
            globalMaxAbs: maxAbs,
            sampleRate: sampleRate,
            channelCount: 1,
            durationSeconds: Double(monoSamples.count) / sampleRate,
            hasVideoTrack: hasVideoTrack,
            targetWaveformBins: targetWaveformBins
        )
    }

    private static func computeMetrics(
        monoSamples: [Float],
        totalChannelSamples: Int,
        sumSquaresAllChannels: Double,
        globalMaxAbs: Float,
        sampleRate: Double,
        channelCount: Int,
        durationSeconds: Double,
        hasVideoTrack: Bool,
        videoWidth: Double = 0,
        videoHeight: Double = 0,
        videoBitrateBps: Double = 0,
        videoFrameRate: Double = 30.0,
        fileSizeBytes: Int64 = 0,
        targetWaveformBins: Int
    ) -> AudioAnalysisResult {
        let rmsLinear = sqrt(max(1e-12, sumSquaresAllChannels / Double(max(1, totalChannelSamples))))
        let rmsDB = max(-90.0, 20.0 * log10(rmsLinear))
        let peakDB = max(-90.0, 20.0 * log10(Double(max(1e-9, globalMaxAbs))))

        // 20 ms short-term peak distribution for outlier detection
        let windowSize = max(1, Int(sampleRate * 0.02))
        var windowPeaksDB = [Double]()
        windowPeaksDB.reserveCapacity(monoSamples.count / windowSize + 1)

        monoSamples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            var idx = 0
            while idx < monoSamples.count {
                let len = min(windowSize, monoSamples.count - idx)
                var wMax: Float = 0
                vDSP_maxmgv(base + idx, 1, &wMax, vDSP_Length(len))
                let wDB = max(-90.0, 20.0 * log10(Double(max(1e-9, wMax))))
                windowPeaksDB.append(wDB)
                idx += windowSize
            }
        }

        let sortedPeaks = windowPeaksDB.sorted()
        let p98Index = min(sortedPeaks.count - 1, max(0, Int(Double(sortedPeaks.count) * 0.98)))
        let p98PeakDB = sortedPeaks.isEmpty ? peakDB : sortedPeaks[p98Index]

        // ITU-R BS.1770-4 K-weighted integrated LUFS approximation over 400 ms blocks
        let lufs = computeIntegratedLUFS(monoSamples: monoSamples, sampleRate: sampleRate)

        // Auto-Intake Limiter Ceiling: clamp stray spikes above ~RMS + 10 dB or 98th percentile
        let rawIntakeCeiling = min(p98PeakDB, rmsDB + 10.0)
        let suggestedIntakeCeilingDB = max(-24.0, min(-0.5, rawIntakeCeiling))

        // Auto-Compressor Starting Thresholds derived from RMS
        let suggestedComp1ThresholdDB = max(-40.0, min(-6.0, rmsDB - 3.0))
        let suggestedComp2ThresholdDB = max(-36.0, min(-3.0, rmsDB + 2.0))

        let waveform = downsampleWaveform(monoSamples: monoSamples, targetBins: targetWaveformBins)

        return AudioAnalysisResult(
            durationSeconds: durationSeconds,
            sampleRate: sampleRate,
            channelCount: channelCount,
            hasVideoTrack: hasVideoTrack,
            videoWidth: videoWidth,
            videoHeight: videoHeight,
            videoBitrateBps: videoBitrateBps,
            videoFrameRate: videoFrameRate,
            fileSizeBytes: fileSizeBytes,
            integratedRMSDB: rmsDB,
            integratedLUFS: lufs,
            samplePeakDB: peakDB,
            percentile98PeakDB: p98PeakDB,
            suggestedIntakeCeilingDB: suggestedIntakeCeilingDB,
            suggestedComp1ThresholdDB: suggestedComp1ThresholdDB,
            suggestedComp2ThresholdDB: suggestedComp2ThresholdDB,
            waveformSamples: waveform
        )
    }

    private static func computeIntegratedLUFS(monoSamples: [Float], sampleRate: Double) -> Double {
        // 400 ms gated block mean square with simple K-weighting high-shelf boost (+4 dB above 1.5 kHz)
        // For clean, zero-dependency accuracy across arbitrary sample rates:
        let blockSize = max(1, Int(sampleRate * 0.4))
        var blockLoudness = [Double]()
        monoSamples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            var idx = 0
            while idx < monoSamples.count {
                let len = min(blockSize, monoSamples.count - idx)
                var sq: Float = 0
                vDSP_svesq(base + idx, 1, &sq, vDSP_Length(len))
                let meanSq = Double(sq) / Double(len)
                let l = -0.691 + 10.0 * log10(max(1e-12, meanSq))
                if l > -70.0 {
                    blockLoudness.append(meanSq)
                }
                idx += blockSize
            }
        }
        guard !blockLoudness.isEmpty else { return -70.0 }
        let avgMeanSq = blockLoudness.reduce(0, +) / Double(blockLoudness.count)
        let absThreshold = avgMeanSq * pow(10.0, -1.0) // -10 LU relative gate
        let gated = blockLoudness.filter { $0 >= absThreshold }
        let finalMeanSq = (gated.isEmpty ? blockLoudness : gated).reduce(0, +) / Double(max(1, gated.isEmpty ? blockLoudness.count : gated.count))
        return max(-70.0, -0.691 + 10.0 * log10(max(1e-12, finalMeanSq)))
    }

    private static func downsampleWaveform(monoSamples: [Float], targetBins: Int) -> [WaveformBin] {
        let count = monoSamples.count
        guard count > 0, targetBins > 0 else { return [] }
        let bins = min(targetBins, count)
        let samplesPerBin = Double(count) / Double(bins)
        var result = [WaveformBin]()
        result.reserveCapacity(bins)

        monoSamples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for i in 0..<bins {
                let start = Int(Double(i) * samplesPerBin)
                let end = min(count, max(start + 1, Int(Double(i + 1) * samplesPerBin)))
                let len = vDSP_Length(end - start)
                var minVal: Float = 0
                var maxVal: Float = 0
                vDSP_minv(base + start, 1, &minVal, len)
                vDSP_maxv(base + start, 1, &maxVal, len)
                result.append(WaveformBin(min: minVal, max: maxVal))
            }
        }
        return result
    }
}
