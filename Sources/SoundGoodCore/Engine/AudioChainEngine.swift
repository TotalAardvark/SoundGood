import Accelerate
import AudioToolbox
import AVFoundation
import Foundation
import Observation

public enum AudioChainEngineError: Error, LocalizedError {
    case failedToLoadAudio(String)
    case offlineRenderFailed(String)

    public var errorDescription: String? {
        switch self {
        case .failedToLoadAudio(let msg): return "Failed to load audio into engine: \(msg)"
        case .offlineRenderFailed(let msg): return "Offline audio render failed: \(msg)"
        }
    }
}

/// Hosts the 5-stage Apple CoreAudio AU signal chain with parallel Dry/Wet mixing,
/// per-module input/output dB metering, real-time playback, and offline rendering.
@MainActor
@Observable
public final class AudioChainEngine {
    public var state: SignalChainState

    // Live playback engine
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var graph: ChainGraph?
    private var audioFile: AVAudioFile?
    private var sourcePCMBuffer: AVAudioPCMBuffer?

    // Playback transport state
    public private(set) var isPlaying: Bool = false
    public private(set) var currentTimeSeconds: Double = 0.0
    public private(set) var totalDurationSeconds: Double = 0.0
    private var playbackStartFrame: AVAudioFramePosition = 0
    private var playbackTimer: Timer?

    // Thread-safe meter storage updated on audio tap threads, read on MainActor
    private let meterLock = NSLock()
    private nonisolated(unsafe) var latestMeters: [ChainModuleID: ModuleMeterReading] = Dictionary(
        uniqueKeysWithValues: ChainModuleID.allCases.map { ($0, ModuleMeterReading()) }
    )

    public init(state: SignalChainState) {
        self.state = state
    }

    public func setState(_ newState: SignalChainState) {
        self.state = newState
        syncParameters()
    }

    // MARK: - Graph Definition

    private struct ChainGraph {
        let dryMixer: AVAudioMixerNode
        let wetMixer: AVAudioMixerNode

        // Tap mixers placed between stages so every module has clean Input & Output dB metering
        let denoiserInTap: AVAudioMixerNode
        let denoiserUnit: AVAudioUnitEffect
        let denoiserOutTap: AVAudioMixerNode

        let intakeInTap: AVAudioMixerNode
        let intakeLimiter: AVAudioUnitEffect
        let intakePostGain: AVAudioMixerNode

        let eqUnit: AVAudioUnitEQ
        let eqOutTap: AVAudioMixerNode

        let comp1Unit: AVAudioUnitEffect
        let comp1OutTap: AVAudioMixerNode

        let finalLimiter: AVAudioUnitEffect
        let finalPostGain: AVAudioMixerNode
    }

    private static func makeAudioUnitEffect(subType: OSType) -> AVAudioUnitEffect {
        let desc = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: subType,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        return AVAudioUnitEffect(audioComponentDescription: desc)
    }

    private func buildGraph(in targetEngine: AVAudioEngine, sourceNode: AVAudioNode, format: AVAudioFormat, installMeterTaps: Bool) -> ChainGraph {
        RNNoiseAudioUnit.registerSubclassIfNeeded()

        let dryMixer = AVAudioMixerNode()
        let wetMixer = AVAudioMixerNode()

        let denoiserInTap = AVAudioMixerNode()
        let denoiserUnit = AVAudioUnitEffect(audioComponentDescription: RNNoiseAudioUnit.componentDescription)
        let denoiserOutTap = AVAudioMixerNode()

        let intakeInTap = AVAudioMixerNode()
        let intakeLimiter = Self.makeAudioUnitEffect(subType: kAudioUnitSubType_PeakLimiter)
        let intakePostGain = AVAudioMixerNode()

        let eqUnit = AVAudioUnitEQ(numberOfBands: 5)
        let eqOutTap = AVAudioMixerNode()

        let comp1Unit = Self.makeAudioUnitEffect(subType: kAudioUnitSubType_DynamicsProcessor)
        let comp1OutTap = AVAudioMixerNode()

        let finalLimiter = Self.makeAudioUnitEffect(subType: kAudioUnitSubType_PeakLimiter)
        let finalPostGain = AVAudioMixerNode()

        let nodes: [AVAudioNode] = [
            dryMixer, wetMixer,
            denoiserInTap, denoiserUnit, denoiserOutTap,
            intakeInTap, intakeLimiter, intakePostGain,
            eqUnit, eqOutTap,
            comp1Unit, comp1OutTap,
            finalLimiter, finalPostGain
        ]
        for node in nodes {
            targetEngine.attach(node)
        }

        // Parallel split from sourceNode -> Dry & Wet using AVAudioConnectionPoint
        // (calling connect() twice from the same output bus would otherwise replace the first connection)
        let mainMixer = targetEngine.mainMixerNode
        let splitPoints = [
            AVAudioConnectionPoint(node: dryMixer, bus: 0),
            AVAudioConnectionPoint(node: denoiserInTap, bus: 0)
        ]
        targetEngine.connect(sourceNode, to: splitPoints, fromBus: 0, format: format)
        targetEngine.connect(dryMixer, to: mainMixer, format: format)

        // Wet signal chain starts with Denoiser first, then continues into Intake Limiter, EQ, Comp, Final Limiter
        targetEngine.connect(denoiserInTap, to: denoiserUnit, format: format)
        targetEngine.connect(denoiserUnit, to: denoiserOutTap, format: format)
        targetEngine.connect(denoiserOutTap, to: intakeInTap, format: format)

        targetEngine.connect(intakeInTap, to: intakeLimiter, format: format)
        targetEngine.connect(intakeLimiter, to: intakePostGain, format: format)
        targetEngine.connect(intakePostGain, to: eqUnit, format: format)
        targetEngine.connect(eqUnit, to: eqOutTap, format: format)
        targetEngine.connect(eqOutTap, to: comp1Unit, format: format)
        targetEngine.connect(comp1Unit, to: comp1OutTap, format: format)
        targetEngine.connect(comp1OutTap, to: finalLimiter, format: format)
        targetEngine.connect(finalLimiter, to: finalPostGain, format: format)
        targetEngine.connect(finalPostGain, to: wetMixer, format: format)
        targetEngine.connect(wetMixer, to: mainMixer, format: format)

        let built = ChainGraph(
            dryMixer: dryMixer,
            wetMixer: wetMixer,
            denoiserInTap: denoiserInTap,
            denoiserUnit: denoiserUnit,
            denoiserOutTap: denoiserOutTap,
            intakeInTap: intakeInTap,
            intakeLimiter: intakeLimiter,
            intakePostGain: intakePostGain,
            eqUnit: eqUnit,
            eqOutTap: eqOutTap,
            comp1Unit: comp1Unit,
            comp1OutTap: comp1OutTap,
            finalLimiter: finalLimiter,
            finalPostGain: finalPostGain
        )

        if installMeterTaps {
            installTaps(on: built, format: format)
        }
        applyParameters(to: built)
        return built
    }

    // MARK: - Load Media for Live Playback

    public func load(url: URL) async throws {
        stop()
        let buffer = try await Self.readPCMBuffer(from: url)
        self.sourcePCMBuffer = buffer
        self.totalDurationSeconds = Double(buffer.frameLength) / buffer.format.sampleRate
        self.currentTimeSeconds = 0.0
        self.playbackStartFrame = 0

        let newEngine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        newEngine.attach(player)

        let builtGraph = buildGraph(in: newEngine, sourceNode: player, format: buffer.format, installMeterTaps: true)
        newEngine.prepare()
        try newEngine.start()

        self.engine = newEngine
        self.playerNode = player
        self.graph = builtGraph
    }

    public func syncParameters() {
        guard let graph else { return }
        applyParameters(to: graph)
    }

    // MARK: - Transport Controls

    public func play() {
        guard let playerNode, let buffer = sourcePCMBuffer, let engine else { return }
        if !engine.isRunning {
            try? engine.start()
        }
        if isPlaying { return }

        scheduleBuffer(playerNode: playerNode, fullBuffer: buffer, startFrame: playbackStartFrame)
        playerNode.play()
        isPlaying = true
        startMeterAndTimeTimer()
    }

    public func pause() {
        guard let playerNode, isPlaying else { return }
        if let nodeTime = playerNode.lastRenderTime,
           let playerTime = playerNode.playerTime(forNodeTime: nodeTime),
           let buffer = sourcePCMBuffer {
            let playedFrames = max(0, playerTime.sampleTime)
            playbackStartFrame = min(AVAudioFramePosition(buffer.frameLength), playbackStartFrame + playedFrames)
            currentTimeSeconds = Double(playbackStartFrame) / buffer.format.sampleRate
        }
        playerNode.stop()
        isPlaying = false
        stopMeterAndTimeTimer()
    }

    public func seek(to seconds: Double) {
        guard let buffer = sourcePCMBuffer else { return }
        let clamped = max(0.0, min(totalDurationSeconds, seconds))
        let targetFrame = AVAudioFramePosition(clamped * buffer.format.sampleRate)
        let wasPlaying = isPlaying
        if wasPlaying {
            playerNode?.stop()
            isPlaying = false
        }
        playbackStartFrame = targetFrame
        currentTimeSeconds = clamped
        if wasPlaying {
            play()
        }
    }

    public func stop() {
        playerNode?.stop()
        engine?.stop()
        engine = nil
        playerNode = nil
        graph = nil
        isPlaying = false
        playbackStartFrame = 0
        currentTimeSeconds = 0.0
        stopMeterAndTimeTimer()
        state.resetMeters()
    }

    private func scheduleBuffer(playerNode: AVAudioPlayerNode, fullBuffer: AVAudioPCMBuffer, startFrame: AVAudioFramePosition) {
        playerNode.stop()
        let total = AVAudioFramePosition(fullBuffer.frameLength)
        let clampedStart = max(0, min(total, startFrame))
        let remaining = AVAudioFrameCount(max(0, total - clampedStart))
        guard remaining > 0 else {
            playbackStartFrame = 0
            currentTimeSeconds = 0
            return
        }

        guard let slice = AVAudioPCMBuffer(pcmFormat: fullBuffer.format, frameCapacity: remaining) else { return }
        slice.frameLength = remaining
        let chCount = Int(fullBuffer.format.channelCount)
        if let srcData = fullBuffer.floatChannelData, let dstData = slice.floatChannelData {
            for ch in 0..<chCount {
                let srcPtr = srcData[ch].advanced(by: Int(clampedStart))
                dstData[ch].update(from: srcPtr, count: Int(remaining))
            }
        }

        playerNode.scheduleBuffer(slice, at: nil, options: []) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isPlaying else { return }
                // Check if reached end
                if self.currentTimeSeconds >= self.totalDurationSeconds - 0.05 {
                    self.isPlaying = false
                    self.playbackStartFrame = 0
                    self.currentTimeSeconds = 0.0
                    self.stopMeterAndTimeTimer()
                }
            }
        }
    }

    private func startMeterAndTimeTimer() {
        stopMeterAndTimeTimer()
        playbackTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickPlaybackAndMeters()
            }
        }
    }

    private func stopMeterAndTimeTimer() {
        playbackTimer?.invalidate()
        playbackTimer = nil
    }

    private func tickPlaybackAndMeters() {
        if isPlaying, let playerNode, let buffer = sourcePCMBuffer,
           let nodeTime = playerNode.lastRenderTime,
           let playerTime = playerNode.playerTime(forNodeTime: nodeTime) {
            let currentFrame = playbackStartFrame + max(0, playerTime.sampleTime)
            currentTimeSeconds = min(totalDurationSeconds, Double(currentFrame) / buffer.format.sampleRate)
        }

        if let au = graph?.denoiserUnit.auAudioUnit as? RNNoiseAudioUnit {
            state.denoiserVADActivity = Double(au.vadActivity)
        }

        meterLock.lock()
        let snapshot = latestMeters
        meterLock.unlock()
        state.meters = snapshot
    }

    // MARK: - Offline Rendering (Export & Verification)

    public func renderOffline(sourceURL: URL) async throws -> AVAudioPCMBuffer {
        let buffer = try await Self.readPCMBuffer(from: sourceURL)
        return try renderOffline(buffer: buffer)
    }

    public func renderOffline(buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        let offlineEngine = AVAudioEngine()
        let offlinePlayer = AVAudioPlayerNode()
        offlineEngine.attach(offlinePlayer)

        _ = buildGraph(in: offlineEngine, sourceNode: offlinePlayer, format: buffer.format, installMeterTaps: false)

        let maxFrames: AVAudioFrameCount = 4096
        try offlineEngine.enableManualRenderingMode(.offline, format: buffer.format, maximumFrameCount: maxFrames)
        try offlineEngine.start()

        offlinePlayer.scheduleBuffer(buffer, at: nil, options: [])
        offlinePlayer.play()

        let totalFrames = buffer.frameLength
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: totalFrames) else {
            throw AudioChainEngineError.offlineRenderFailed("Unable to allocate output buffer.")
        }
        outputBuffer.frameLength = totalFrames

        guard let scratch = AVAudioPCMBuffer(pcmFormat: offlineEngine.manualRenderingFormat, frameCapacity: maxFrames) else {
            throw AudioChainEngineError.offlineRenderFailed("Unable to allocate scratch buffer.")
        }

        var framesRendered: AVAudioFrameCount = 0
        while framesRendered < totalFrames {
            let framesToRender = min(maxFrames, totalFrames - framesRendered)
            let status = try offlineEngine.renderOffline(framesToRender, to: scratch)
            switch status {
            case .success:
                let chCount = Int(buffer.format.channelCount)
                if let src = scratch.floatChannelData, let dst = outputBuffer.floatChannelData {
                    for ch in 0..<chCount {
                        dst[ch].advanced(by: Int(framesRendered)).update(from: src[ch], count: Int(scratch.frameLength))
                    }
                }
                framesRendered += scratch.frameLength
            case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
                break
            case .error:
                throw AudioChainEngineError.offlineRenderFailed("Manual render returned error.")
            @unknown default:
                break
            }
        }

        offlinePlayer.stop()
        offlineEngine.stop()
        return outputBuffer
    }

    // MARK: - AU Parameter Application

    private func applyParameters(to graph: ChainGraph) {
        // Wet/Dry Mix
        let wet = Float(max(0.0, min(1.0, state.wetDryMix)))
        graph.wetMixer.outputVolume = wet
        graph.dryMixer.outputVolume = 1.0 - wet

        // 0. Voice Denoiser (RNNoise)
        applyDenoiser(state.denoiser, unit: graph.denoiserUnit)

        // 1. Intake Limiter
        applyLimiter(state.intakeLimiter, unit: graph.intakeLimiter, postGain: graph.intakePostGain)

        // 2. Parametric EQ
        graph.eqUnit.bypass = state.parametricEQ.isBypassed
        for (idx, band) in state.parametricEQ.bands.enumerated() where idx < graph.eqUnit.bands.count {
            let eqBand = graph.eqUnit.bands[idx]
            eqBand.bypass = !band.isEnabled
            eqBand.frequency = Float(band.frequencyHz)
            eqBand.gain = Float(band.gainDB)
            eqBand.bandwidth = Float(band.bandwidthOctaves)
            switch band.filterType {
            case .highPass: eqBand.filterType = .highPass
            case .lowShelf: eqBand.filterType = .lowShelf
            case .parametric: eqBand.filterType = .parametric
            case .highShelf: eqBand.filterType = .highShelf
            }
        }

        // 3. Compressor Stage 1 (4:1)
        applyCompressor(state.compressorStage1, unit: graph.comp1Unit)

        // 4. Final Hard Limiter (-0.3 dB)
        applyLimiter(state.finalLimiter, unit: graph.finalLimiter, postGain: graph.finalPostGain)
    }

    private func applyDenoiser(_ params: DenoiserParameters, unit: AVAudioUnitEffect) {
        unit.bypass = params.isBypassed
        if let au = unit.auAudioUnit as? RNNoiseAudioUnit {
            au.updateParameters(RNNoiseAudioUnit.Parameters(
                isBypassed: params.isBypassed,
                wetDryMix: Float(params.wetDryMix),
                maxAttenuationDB: Float(params.maxAttenuationDB),
                vadThreshold: Float(params.vadThreshold),
                outputGainDB: Float(params.outputGainDB),
                stereoLinked: params.stereoLinked
            ))
        }
    }

    private func applyLimiter(_ params: LimiterParameters, unit: AVAudioUnitEffect, postGain: AVAudioMixerNode) {
        unit.bypass = params.isBypassed
        if params.isBypassed {
            postGain.outputVolume = 1.0
            return
        }
        let au = unit.audioUnit
        let attackSec = Float32(max(0.001, min(0.03, params.attackMs / 1000.0)))
        let releaseSec = Float32(max(0.001, min(0.06, params.releaseMs / 1000.0)))
        // AUPeakLimiter brickwalls at 0 dBFS. Setting preGain = -ceilingDB and postGain = ceilingDB
        // creates an exact ceiling at `ceilingDB` without boosting quiet audio.
        let preGainDB = Float32(max(-40.0, min(40.0, -params.ceilingDB + params.inputGainDB)))

        AudioUnitSetParameter(au, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, attackSec, 0)
        AudioUnitSetParameter(au, kLimiterParam_DecayTime, kAudioUnitScope_Global, 0, releaseSec, 0)
        AudioUnitSetParameter(au, kLimiterParam_PreGain, kAudioUnitScope_Global, 0, preGainDB, 0)

        postGain.outputVolume = Float(pow(10.0, params.ceilingDB / 20.0))
    }

    private func applyCompressor(_ params: CompressorParameters, unit: AVAudioUnitEffect) {
        unit.bypass = params.isBypassed
        let au = unit.audioUnit
        let threshold = Float32(max(-40.0, min(20.0, params.thresholdDB)))
        // Map ratio (e.g. 4:1 -> 10 dB headroom, 8:1 -> 5 dB headroom)
        let headRoom = Float32(max(0.5, min(40.0, 40.0 / max(1.0, params.ratio))))
        let attackSec = Float32(max(0.0001, min(0.2, params.attackMs / 1000.0)))
        let releaseSec = Float32(max(0.01, min(3.0, params.releaseMs / 1000.0)))
        let masterGain = Float32(max(-40.0, min(40.0, params.makeupGainDB)))

        AudioUnitSetParameter(au, kDynamicsProcessorParam_Threshold, kAudioUnitScope_Global, 0, threshold, 0)
        AudioUnitSetParameter(au, kDynamicsProcessorParam_HeadRoom, kAudioUnitScope_Global, 0, headRoom, 0)
        AudioUnitSetParameter(au, kDynamicsProcessorParam_ExpansionRatio, kAudioUnitScope_Global, 0, 1.0, 0)
        AudioUnitSetParameter(au, kDynamicsProcessorParam_AttackTime, kAudioUnitScope_Global, 0, attackSec, 0)
        AudioUnitSetParameter(au, kDynamicsProcessorParam_ReleaseTime, kAudioUnitScope_Global, 0, releaseSec, 0)
        AudioUnitSetParameter(au, kDynamicsProcessorParam_OverallGain, kAudioUnitScope_Global, 0, masterGain, 0)
    }

    // MARK: - Per-Module Metering Taps

    private func installTaps(on graph: ChainGraph, format: AVAudioFormat) {
        let tapSize: AVAudioFrameCount = 1024

        installPeakTap(on: graph.denoiserInTap, format: format, size: tapSize) { [weak self] db in
            self?.updateMeter(.denoiser, isInput: true, db: db)
        }
        installPeakTap(on: graph.denoiserOutTap, format: format, size: tapSize) { [weak self] db in
            self?.updateMeter(.denoiser, isInput: false, db: db)
        }
        installPeakTap(on: graph.intakeInTap, format: format, size: tapSize) { [weak self] db in
            self?.updateMeter(.intakeLimiter, isInput: true, db: db)
        }
        installPeakTap(on: graph.intakePostGain, format: format, size: tapSize) { [weak self] db in
            self?.updateMeter(.intakeLimiter, isInput: false, db: db)
            self?.updateMeter(.parametricEQ, isInput: true, db: db)
        }
        installPeakTap(on: graph.eqOutTap, format: format, size: tapSize) { [weak self] db in
            self?.updateMeter(.parametricEQ, isInput: false, db: db)
            self?.updateMeter(.compressorStage1, isInput: true, db: db)
        }
        installPeakTap(on: graph.comp1OutTap, format: format, size: tapSize) { [weak self] db in
            self?.updateMeter(.compressorStage1, isInput: false, db: db)
            self?.updateMeter(.finalLimiter, isInput: true, db: db)
        }
        installPeakTap(on: graph.finalPostGain, format: format, size: tapSize) { [weak self] db in
            self?.updateMeter(.finalLimiter, isInput: false, db: db)
        }
    }

    private func installPeakTap(on node: AVAudioNode, format: AVAudioFormat, size: AVAudioFrameCount, onDB: @escaping @Sendable (Double) -> Void) {
        node.installTap(onBus: 0, bufferSize: size, format: format) { buffer, _ in
            guard let channelData = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            let channels = Int(buffer.format.channelCount)
            guard frames > 0 else { return }

            var peak: Float = 0
            for ch in 0..<channels {
                var chPeak: Float = 0
                vDSP_maxmgv(channelData[ch], 1, &chPeak, vDSP_Length(frames))
                if chPeak > peak { peak = chPeak }
            }
            let db = max(-60.0, 20.0 * log10(Double(max(1e-6, peak))))
            onDB(db)
        }
    }

    private nonisolated func updateMeter(_ id: ChainModuleID, isInput: Bool, db: Double) {
        meterLock.lock()
        var current = latestMeters[id] ?? ModuleMeterReading()
        if isInput {
            current.inputDB = db
        } else {
            current.outputDB = db
        }
        latestMeters[id] = current
        meterLock.unlock()
    }

    // MARK: - PCM Reader Helper

    public static func readPCMBuffer(from url: URL) async throws -> AVAudioPCMBuffer {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let audioTrack = tracks.first else {
            throw AudioChainEngineError.failedToLoadAudio("No audio track found.")
        }

        let descriptions = try await audioTrack.load(.formatDescriptions)
        var sampleRate = 48_000.0
        var channels: AVAudioChannelCount = 2
        if let desc = descriptions.first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
            if asbd.mSampleRate > 0 { sampleRate = asbd.mSampleRate }
            if asbd.mChannelsPerFrame > 0 { channels = min(2, max(1, AVAudioChannelCount(asbd.mChannelsPerFrame))) }
        }

        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: channels, interleaved: false) else {
            throw AudioChainEngineError.failedToLoadAudio("Unsupported audio format.")
        }

        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: true,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: Int(channels)
        ]
        let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
        guard reader.canAdd(trackOutput) else {
            throw AudioChainEngineError.failedToLoadAudio("Cannot read audio track.")
        }
        reader.add(trackOutput)
        guard reader.startReading() else {
            throw AudioChainEngineError.failedToLoadAudio(reader.error?.localizedDescription ?? "Unknown error")
        }

        var chunks = [AVAudioPCMBuffer]()
        var totalFrames: AVAudioFrameCount = 0

        while let sampleBuffer = trackOutput.copyNextSampleBuffer() {
            let numSamples = CMSampleBufferGetNumSamples(sampleBuffer)
            guard numSamples > 0 else { continue }
            guard let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(numSamples)) else { continue }
            chunk.frameLength = AVAudioFrameCount(numSamples)

            let ablSize = MemoryLayout<AudioBufferList>.size + max(0, Int(channels) - 1) * MemoryLayout<AudioBuffer>.size
            let ablRaw = UnsafeMutableRawPointer.allocate(byteCount: ablSize, alignment: MemoryLayout<AudioBufferList>.alignment)
            defer { ablRaw.deallocate() }
            let ablPtr = ablRaw.bindMemory(to: AudioBufferList.self, capacity: 1)

            var blockBufferOut: CMBlockBuffer?
            let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
                sampleBuffer,
                bufferListSizeNeededOut: nil,
                bufferListOut: ablPtr,
                bufferListSize: ablSize,
                blockBufferAllocator: nil,
                blockBufferMemoryAllocator: nil,
                flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
                blockBufferOut: &blockBufferOut
            )
            guard status == noErr else { continue }

            let buffers = UnsafeMutableAudioBufferListPointer(ablPtr)
            if let dstData = chunk.floatChannelData {
                for ch in 0..<min(Int(channels), buffers.count) {
                    if let src = buffers[ch].mData?.assumingMemoryBound(to: Float.self) {
                        dstData[ch].update(from: src, count: numSamples)
                    }
                }
            }
            chunks.append(chunk)
            totalFrames += AVAudioFrameCount(numSamples)
        }

        if reader.status == .failed {
            throw AudioChainEngineError.failedToLoadAudio(reader.error?.localizedDescription ?? "Reader failed")
        }
        guard totalFrames > 0,
              let combined = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames) else {
            throw AudioChainEngineError.failedToLoadAudio("Audio track is empty.")
        }
        combined.frameLength = totalFrames

        var offset = 0
        if let dstData = combined.floatChannelData {
            for chunk in chunks {
                let len = Int(chunk.frameLength)
                if let srcData = chunk.floatChannelData {
                    for ch in 0..<Int(channels) {
                        dstData[ch].advanced(by: offset).update(from: srcData[ch], count: len)
                    }
                }
                offset += len
            }
        }
        return combined
    }
}
