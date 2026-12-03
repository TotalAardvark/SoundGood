import AVFoundation
import Foundation
import SoundGoodCore

#if canImport(XCTest)
import XCTest

final class SoundGoodCoreTests: XCTestCase {
    func testAnalyzerDetectsOutlierSpike() async throws {
        try await SoundGoodVerification.verifyAnalyzerDetectsOutlierSpike()
    }

    @MainActor
    func testAudioChainEngineOfflineRenderAndLimiter() async throws {
        try await SoundGoodVerification.verifyAudioChainEngineOfflineRender()
    }

    @MainActor
    func testExportOptionsAudioOnlyPreservesVideoSettings() {
        SoundGoodVerification.verifyExportOptionsAudioOnlyPreservation()
    }

    @MainActor
    func testVideoExporterPassthrough() async throws {
        try await SoundGoodVerification.verifyVideoExporterPassthrough()
    }

    func testVideoCompressionPlans() {
        SoundGoodVerification.verifyVideoCompressionPlans()
    }

    @MainActor
    func testVideoExporterDownscale() async throws {
        try await SoundGoodVerification.verifyVideoExporterDownscale()
    }

    @MainActor
    func testSignalChainPersistenceAndPeakGain() {
        SoundGoodVerification.verifySignalChainPersistenceAndPeakGain()
    }

    func testDenoiserDirectDSP() {
        SoundGoodVerification.verifyDenoiserDirectDSP()
    }

    @MainActor
    func testDenoiserInChainOfflineRender() async throws {
        try await SoundGoodVerification.verifyDenoiserInChainOfflineRender()
    }
}
#endif

public enum SoundGoodVerification {
    public static func verifyAnalyzerDetectsOutlierSpike() async throws {
        let sampleRate = 48_000.0
        let count = Int(sampleRate * 1.0)
        // -18 dBFS sine wave (~0.1259 amplitude)
        var samples = (0..<count).map { i in
            Float(0.1259) * sin(2.0 * .pi * 440.0 * Float(i) / Float(sampleRate))
        }
        // Inject a single stray pop at -0.5 dBFS (~0.944 amplitude)
        samples[12_000] = 0.944
        samples[12_001] = -0.944

        let result = AudioAnalyzer.analyzeMonoBuffer(samples, sampleRate: sampleRate, hasVideoTrack: false)
        assert(result.samplePeakDB > -1.0, "Expected sample peak near -0.5 dB, got \(result.samplePeakDB)")
        assert(result.integratedRMSDB < -18.0 && result.integratedRMSDB > -23.0, "Expected RMS near -21 dB, got \(result.integratedRMSDB)")
        assert(result.suggestedIntakeCeilingDB < result.samplePeakDB - 2.0, "Expected intake ceiling (\(result.suggestedIntakeCeilingDB)) to clamp below stray spike (\(result.samplePeakDB))")
        assert(result.waveformSamples.count == 500, "Expected 500 waveform bins")
    }

    @MainActor
    public static func verifyAudioChainEngineOfflineRender() async throws {
        let sampleRate = 48_000.0
        let frameCount = AVAudioFrameCount(sampleRate * 0.5)
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount

        let ptr = buffer.floatChannelData![0]
        for i in 0..<Int(frameCount) {
            ptr[i] = 0.5 * sin(2.0 * .pi * 440.0 * Float(i) / Float(sampleRate))
        }

        let suiteName = "SoundGoodTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = SignalChainState(defaults: defaults)
        state.volumeBoost = 0.8
        state.wetDryMix = 1.0
        let engine = AudioChainEngine(state: state)

        let rendered = try engine.renderOffline(buffer: buffer)
        assert(rendered.frameLength == frameCount, "Rendered frame count mismatch")

        // Verify Final Hard Limiter keeps peak <= -0.25 dBFS (allowing tiny float tolerance around -0.3 dB)
        var maxSample: Float = 0
        let outPtr = rendered.floatChannelData![0]
        for i in 0..<Int(rendered.frameLength) {
            let absVal = abs(outPtr[i])
            if absVal > maxSample { maxSample = absVal }
        }
        let maxDB = 20.0 * log10(Double(max(1e-9, maxSample)))
        assert(maxDB <= -0.20, "Final limiter exceeded -0.3 dB ceiling: \(maxDB) dB")
        assert(maxDB > -30.0, "Rendered audio was unexpectedly silent: \(maxDB) dB")
    }

    @MainActor
    public static func verifyExportOptionsAudioOnlyPreservation() {
        let store = ExportOptionsStore(initial: ExportSettings(audioOnly: false, overwriteOriginal: true, sizeReduction: .low))
        store.configureForInput(hasVideoTrack: false)
        assert(store.isCurrentInputAudioOnly == true)
        assert(store.currentSettings.audioOnly == true)
        store.commitUsedSettings()

        // Next video file should restore savedVideoSettings.audioOnly == false
        store.configureForInput(hasVideoTrack: true)
        assert(store.isCurrentInputAudioOnly == false)
        assert(store.currentSettings.audioOnly == false)
        assert(store.currentSettings.sizeReduction == .low)
        assert(store.currentSettings.overwriteOriginal == true)
    }

    @MainActor
    public static func verifyVideoExporterPassthrough() async throws {
        // Generate a tiny 0.5s synthetic .mp4 with 1 video frame + audio tone
        let tempDir = FileManager.default.temporaryDirectory
        let srcURL = tempDir.appendingPathComponent("soundgood_test_\(UUID().uuidString).mp4")
        let outURL = tempDir.appendingPathComponent("soundgood_out_\(UUID().uuidString).mp4")
        defer {
            try? FileManager.default.removeItem(at: srcURL)
            try? FileManager.default.removeItem(at: outURL)
        }

        try await createSyntheticMP4(at: srcURL)

        let analysis = try await AudioAnalyzer.analyze(url: srcURL)
        assert(analysis.hasVideoTrack == true, "Synthetic MP4 should have video track")

        let suiteName = "SoundGoodTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = SignalChainState(defaults: defaults)
        state.configureFromAnalysis(analysis)
        let engine = AudioChainEngine(state: state)

        let exportedURL = try await VideoExporter.export(
            sourceURL: srcURL,
            destinationURL: outURL,
            settings: ExportSettings(audioOnly: false, overwriteOriginal: false, sizeReduction: .off),
            engine: engine
        )

        assert(FileManager.default.fileExists(atPath: exportedURL.path), "Exported MP4 missing")
        let outAsset = AVURLAsset(url: exportedURL)
        let vTracks = try await outAsset.loadTracks(withMediaType: .video)
        let aTracks = try await outAsset.loadTracks(withMediaType: .audio)
        assert(!vTracks.isEmpty, "Exported MP4 missing video track")
        assert(!aTracks.isEmpty, "Exported MP4 missing audio track")
    }

    public static func verifyVideoCompressionPlans() {
        // 1. Large 4K landscape clip (3840x2160 @ 30fps, 50 Mbps)
        let fourKSize = CGSize(width: 3840, height: 2160)
        let low4K = VideoSizeReduction.low.compressionPlan(naturalSize: fourKSize, inputBitrateBps: 50_000_000, frameRate: 30)
        assert(low4K.displayWidth == 3840 && low4K.displayHeight == 2160, "Low should preserve 4K resolution")
        assert((low4K.targetBitrateBps ?? 0) > 10_000_000 && (low4K.targetBitrateBps ?? 0) < 30_000_000, "Low should cut 4K bitrate noticeably")

        let lower4K = VideoSizeReduction.lower.compressionPlan(naturalSize: fourKSize, inputBitrateBps: 50_000_000, frameRate: 30)
        assert(lower4K.displayWidth == 1920 && lower4K.displayHeight == 1080, "Lower should cap 4K to 1080p")
        assert((lower4K.targetBitrateBps ?? 0) >= 3_000_000 && (lower4K.targetBitrateBps ?? 0) <= 5_000_000, "Lower 1080p30 should be ~3-5 Mbps")

        let lowest4K = VideoSizeReduction.lowest.compressionPlan(naturalSize: fourKSize, inputBitrateBps: 50_000_000, frameRate: 30)
        assert(lowest4K.displayWidth == 1280 && lowest4K.displayHeight == 720, "Lowest should cap 4K to 720p")
        assert((lowest4K.targetBitrateBps ?? 0) >= 2_000_000 && (lowest4K.targetBitrateBps ?? 0) <= 2_500_000, "Lowest 720p30 should be ~2.0-2.5 Mbps")

        // 2a. Portrait clip (1376x2446 @ 23.98fps, 15 Mbps)
        let portraitSize = CGSize(width: 1376, height: 2446)
        let lowestPortrait = VideoSizeReduction.lowest.compressionPlan(naturalSize: portraitSize, inputBitrateBps: 15_000_000, frameRate: 23.98)
        assert(lowestPortrait.displayWidth == 720 && lowestPortrait.displayHeight == 1280, "Portrait Lowest should scale to 720x1280, got \(lowestPortrait.displayWidth)x\(lowestPortrait.displayHeight)")
        assert(lowestPortrait.naturalWidth % 2 == 0 && lowestPortrait.naturalHeight % 2 == 0, "Dimensions must be even")
        assert((lowestPortrait.targetBitrateBps ?? 0) >= 2_000_000 && (lowestPortrait.targetBitrateBps ?? 0) <= 2_500_000, "Portrait Lowest 24fps should be ~2.0-2.5 Mbps")

        // 2b. Rotated portrait clip (natural 1920x1080 with 90-degree transform)
        let rotatedTransform = CGAffineTransform(rotationAngle: .pi / 2)
        let lowestRotated = VideoSizeReduction.lowest.compressionPlan(naturalSize: CGSize(width: 1920, height: 1080), preferredTransform: rotatedTransform, inputBitrateBps: 20_000_000, frameRate: 30)
        assert(lowestRotated.naturalWidth == 1280 && lowestRotated.naturalHeight == 720, "Rotated track dimensions should stay 1280x720")
        assert(lowestRotated.displayWidth == 720 && lowestRotated.displayHeight == 1280, "Rotated display dimensions should be 720x1280")

        // 3. Already-compressed / low-bitrate clip (1080p @ 1.5 Mbps)
        let lean1080p = CGSize(width: 1920, height: 1080)
        let lowLean = VideoSizeReduction.low.compressionPlan(naturalSize: lean1080p, inputBitrateBps: 1_500_000, frameRate: 30)
        assert(lowLean.isPassthrough, "Already-lean 1080p clip should passthrough on Low to avoid bloat")
        let lowerLean = VideoSizeReduction.lower.compressionPlan(naturalSize: lean1080p, inputBitrateBps: 1_500_000, frameRate: 30)
        assert(lowerLean.isPassthrough, "Already-lean 1080p clip should passthrough on Lower to avoid bloat")
        let lowestLean = VideoSizeReduction.lowest.compressionPlan(naturalSize: lean1080p, inputBitrateBps: 1_500_000, frameRate: 30)
        assert((lowestLean.targetBitrateBps ?? 0) <= 1_500_000, "Lowest must never exceed source bitrate")

        // 4. Already-small resolution clip (720p @ 3.0 Mbps) - never upscale
        let small720p = CGSize(width: 1280, height: 720)
        let lowerSmall = VideoSizeReduction.lower.compressionPlan(naturalSize: small720p, inputBitrateBps: 3_000_000, frameRate: 30)
        assert(lowerSmall.displayWidth == 1280 && lowerSmall.displayHeight == 720, "Lower must not upscale 720p")
        let lowestSmall = VideoSizeReduction.lowest.compressionPlan(naturalSize: small720p, inputBitrateBps: 3_000_000, frameRate: 30)
        assert(lowestSmall.displayWidth == 1280 && lowestSmall.displayHeight == 720, "Lowest must not upscale 720p")
    }

    @MainActor
    public static func verifyVideoExporterDownscale() async throws {
        let tempDir = FileManager.default.temporaryDirectory
        let srcURL = tempDir.appendingPathComponent("soundgood_hd_src_\(UUID().uuidString).mp4")
        let outURL = tempDir.appendingPathComponent("soundgood_hd_out_\(UUID().uuidString).mp4")
        defer {
            try? FileManager.default.removeItem(at: srcURL)
            try? FileManager.default.removeItem(at: outURL)
        }

        try await createSyntheticMP4(at: srcURL, width: 1920, height: 1080)
        let analysis = try await AudioAnalyzer.analyze(url: srcURL)
        let suiteName = "SoundGoodTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = SignalChainState(defaults: defaults)
        state.configureFromAnalysis(analysis)
        let engine = AudioChainEngine(state: state)

        let exportedURL = try await VideoExporter.export(
            sourceURL: srcURL,
            destinationURL: outURL,
            settings: ExportSettings(audioOnly: false, overwriteOriginal: false, sizeReduction: .lowest),
            engine: engine
        )

        let outAsset = AVURLAsset(url: exportedURL)
        let vTracks = try await outAsset.loadTracks(withMediaType: .video)
        guard let vTrack = vTracks.first else {
            assertionFailure("Exported MP4 missing video track")
            return
        }
        let naturalSize = try await vTrack.load(.naturalSize)
        assert(Int(naturalSize.width) == 1280 && Int(naturalSize.height) == 720, "Expected 1080p to downscale to 1280x720 on Lowest, got \(naturalSize)")
    }

    private static func createSyntheticMP4(at url: URL, width: Int = 160, height: Int = 120) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        writer.add(videoInput)

        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 128_000
        ])
        writer.add(audioInput)

        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        // Append 5 video frames (0.5s @ 10fps)
        for i in 0..<5 {
            while !videoInput.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &pb)
            if let pb {
                adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 10))
            }
        }
        videoInput.markAsFinished()

        // Append 0.5s of 440 Hz PCM audio
        let sampleCount = 24_000
        var pcm = (0..<sampleCount).map { i in
            Int16(10_000.0 * sin(2.0 * .pi * 440.0 * Double(i) / 48_000.0))
        }
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var formatDesc: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &formatDesc)

        var blockBuffer: CMBlockBuffer?
        let byteCount = sampleCount * 2
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: byteCount, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: byteCount, flags: 0, blockBufferOut: &blockBuffer)
        if let blockBuffer {
            pcm.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: blockBuffer, offsetIntoDestination: 0, dataLength: byteCount)
            }
            var sampleBuffer: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: nil,
                dataBuffer: blockBuffer,
                formatDescription: formatDesc!,
                sampleCount: sampleCount,
                presentationTimeStamp: .zero,
                packetDescriptions: nil,
                sampleBufferOut: &sampleBuffer
            )
            if let sampleBuffer {
                while !audioInput.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
                audioInput.append(sampleBuffer)
            }
        }
        audioInput.markAsFinished()
        await writer.finishWriting()
    }

    @MainActor
    public static func verifySignalChainPersistenceAndPeakGain() {
        let suiteName = "SoundGoodTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state1 = SignalChainState(defaults: defaults)
        state1.selectedEQPreset = "Warm Podcast"
        state1.compressorStage1.isBypassed = true
        state1.selectedFinalPreset = "Streaming -1.0 dB"

        // Re-create state from same UserDefaults (simulates next launch / next video)
        let state2 = SignalChainState(defaults: defaults)
        assert(state2.selectedEQPreset == "Warm Podcast", "Expected persisted EQ preset")
        assert(state2.compressorStage1.isBypassed == true, "Expected persisted compressor bypass")
        assert(state2.selectedFinalPreset == "Streaming -1.0 dB", "Expected persisted final limiter preset")

        // Configure from analysis with -8.5 dB peak -> limiter inputGainDB should be +8.5 dB
        let analysis = AudioAnalysisResult(
            durationSeconds: 1.0,
            sampleRate: 48_000,
            channelCount: 1,
            hasVideoTrack: true,
            integratedRMSDB: -20.0,
            integratedLUFS: -20.0,
            samplePeakDB: -8.5,
            percentile98PeakDB: -9.0,
            suggestedIntakeCeilingDB: -10.0,
            suggestedComp1ThresholdDB: -23.0,
            suggestedComp2ThresholdDB: -18.0,
            waveformSamples: []
        )
        state2.configureFromAnalysis(analysis)
        assert(abs(state2.finalLimiter.inputGainDB - 8.5) < 0.001, "Expected limiter inputGainDB == 8.5, got \(state2.finalLimiter.inputGainDB)")
        assert(state2.compressorStage1.isBypassed == true, "Expected compressor bypass preserved after analysis")
        assert(state2.selectedEQPreset == "Warm Podcast", "Expected EQ preset preserved after analysis")
    }

    public static func verifyDenoiserDirectDSP() {
        let processor = RNNoiseStereoProcessor()
        let count = 480
        var leftIn = [Float](repeating: 0, count: count)
        var rightIn = [Float](repeating: 0, count: count)
        var leftOut = [Float](repeating: 0, count: count)
        var rightOut = [Float](repeating: 0, count: count)

        for i in 0..<count {
            leftIn[i] = 0.2 * sin(2.0 * .pi * 440.0 * Float(i) / 48000.0)
            rightIn[i] = 0.1 * sin(2.0 * .pi * 880.0 * Float(i) / 48000.0)
        }

        // Test bypass preserves samples bit-identically
        processor.process(
            leftInput: leftIn,
            leftOutput: &leftOut,
            rightInput: rightIn,
            rightOutput: &rightOut,
            count: count,
            isBypassed: true,
            wetDryMix: 1.0,
            maxAttenuationDB: -24.0,
            vadThreshold: 0.15,
            outputGainDB: 0.0,
            stereoLinked: true
        )
        assert(leftOut == leftIn, "Denoiser bypass did not pass through left channel bit-identically")
        assert(rightOut == rightIn, "Denoiser bypass did not pass through right channel bit-identically")

        // Test active processing
        processor.reset()
        processor.process(
            leftInput: leftIn,
            leftOutput: &leftOut,
            rightInput: rightIn,
            rightOutput: &rightOut,
            count: count,
            isBypassed: false,
            wetDryMix: 0.85,
            maxAttenuationDB: -24.0,
            vadThreshold: 0.15,
            outputGainDB: 0.0,
            stereoLinked: true
        )
        for i in 0..<count {
            assert(!leftOut[i].isNaN && !leftOut[i].isInfinite, "Left channel output contains NaN or Inf at sample \(i)")
            assert(!rightOut[i].isNaN && !rightOut[i].isInfinite, "Right channel output contains NaN or Inf at sample \(i)")
        }
        assert(processor.latestVAD >= 0.0 && processor.latestVAD <= 1.0, "VAD score \(processor.latestVAD) out of range [0.0, 1.0]")
    }

    @MainActor
    public static func verifyDenoiserInChainOfflineRender() async throws {
        let sampleRate = 48_000.0
        let frameCount = AVAudioFrameCount(sampleRate * 0.5)
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount

        let leftPtr = buffer.floatChannelData![0]
        let rightPtr = buffer.floatChannelData![1]
        for i in 0..<Int(frameCount) {
            let tone = 0.4 * sin(2.0 * .pi * 440.0 * Float(i) / Float(sampleRate))
            let noise = Float.random(in: -0.05...0.05)
            leftPtr[i] = tone + noise
            rightPtr[i] = tone * 0.8 + noise
        }

        let suiteName = "SoundGoodTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let state = SignalChainState(defaults: defaults)
        state.denoiser.isBypassed = false
        state.denoiser.wetDryMix = 0.85
        state.denoiser.maxAttenuationDB = -20.0
        state.denoiser.vadThreshold = 0.15
        state.wetDryMix = 1.0
        let engine = AudioChainEngine(state: state)

        let rendered = try engine.renderOffline(buffer: buffer)
        assert(rendered.frameLength == frameCount, "Rendered frame count mismatch with denoiser in chain")

        var maxSample: Float = 0
        let outL = rendered.floatChannelData![0]
        let outR = rendered.floatChannelData![1]
        for i in 0..<Int(rendered.frameLength) {
            assert(!outL[i].isNaN && !outL[i].isInfinite, "NaN/Inf in outL at \(i)")
            assert(!outR[i].isNaN && !outR[i].isInfinite, "NaN/Inf in outR at \(i)")
            let absL = abs(outL[i])
            let absR = abs(outR[i])
            if absL > maxSample { maxSample = absL }
            if absR > maxSample { maxSample = absR }
        }
        let maxDB = 20.0 * log10(Double(max(1e-9, maxSample)))
        assert(maxDB <= -0.20, "Final limiter ceiling violated with denoiser: \(maxDB) dB")
        assert(maxDB > -40.0, "Denoised output unexpectedly quiet: \(maxDB) dB")
    }
}
