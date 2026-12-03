import Foundation
import Observation

// MARK: - Module Identifiers

public enum ChainModuleID: String, CaseIterable, Identifiable, Sendable {
    case denoiser
    case intakeLimiter
    case parametricEQ
    case compressorStage1
    case finalLimiter

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .denoiser: return "Voice Denoiser"
        case .intakeLimiter: return "Intake Limiter"
        case .parametricEQ: return "Parametric EQ"
        case .compressorStage1: return "Compressor (4:1)"
        case .finalLimiter: return "Final Limiter"
        }
    }

    public var shortName: String {
        switch self {
        case .denoiser: return "Denoiser"
        case .intakeLimiter: return "Intake"
        case .parametricEQ: return "Para EQ"
        case .compressorStage1: return "Comp 4:1"
        case .finalLimiter: return "Output -0.3"
        }
    }
}

// MARK: - Per-Module Parameter Structs

public struct DenoiserParameters: Equatable, Codable, Sendable {
    public var isBypassed: Bool
    public var wetDryMix: Double // 0.0 ... 1.0 (e.g. 0.85 = 85% wet)
    public var maxAttenuationDB: Double // -40.0 ... -6.0 dB noise floor clamp
    public var vadThreshold: Double // 0.0 ... 1.0 speech detection sensitivity
    public var outputGainDB: Double // -12.0 ... +12.0 dB makeup gain
    public var stereoLinked: Bool // link speech detection across L/R

    public init(
        isBypassed: Bool = false,
        wetDryMix: Double = 0.85,
        maxAttenuationDB: Double = -24.0,
        vadThreshold: Double = 0.15,
        outputGainDB: Double = 0.0,
        stereoLinked: Bool = true
    ) {
        self.isBypassed = isBypassed
        self.wetDryMix = wetDryMix
        self.maxAttenuationDB = maxAttenuationDB
        self.vadThreshold = vadThreshold
        self.outputGainDB = outputGainDB
        self.stereoLinked = stereoLinked
    }
}

public struct LimiterParameters: Equatable, Codable, Sendable {
    public var isBypassed: Bool
    /// Pre-gain applied before limiting (dB). In AUPeakLimiter, `preGain` pushes signal into the 0 dB brickwall,
    /// OR we simulate a ceiling `ceilingDB` by applying `-ceilingDB` preGain? No — AUPeakLimiter's `preGain`
    /// boosts into 0 dB. To implement a true ceiling at `ceilingDB` (e.g. -6 dB or -0.3 dB) without boosting,
    /// we set `preGain = -ceilingDB` on the limiter and attenuate output by `+ceilingDB` on a post-gain mixer!
    /// That way any peak above `ceilingDB` is clamped at `ceilingDB` and the body below `ceilingDB` stays at unity.
    public var ceilingDB: Double
    public var inputGainDB: Double
    public var attackMs: Double
    public var releaseMs: Double

    public init(isBypassed: Bool = false, ceilingDB: Double = -0.3, inputGainDB: Double = 0.0, attackMs: Double = 1.0, releaseMs: Double = 30.0) {
        self.isBypassed = isBypassed
        self.ceilingDB = ceilingDB
        self.inputGainDB = inputGainDB
        self.attackMs = attackMs
        self.releaseMs = releaseMs
    }
}

public struct EQBandParameters: Equatable, Codable, Sendable, Identifiable {
    public enum FilterType: String, Codable, Sendable, CaseIterable {
        case highPass
        case lowShelf
        case parametric
        case highShelf
    }

    public var id: Int
    public var name: String
    public var isEnabled: Bool
    public var filterType: FilterType
    public var frequencyHz: Double
    public var gainDB: Double
    public var bandwidthOctaves: Double

    public init(
        id: Int,
        name: String,
        isEnabled: Bool,
        filterType: FilterType,
        frequencyHz: Double,
        gainDB: Double,
        bandwidthOctaves: Double = 1.0
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.filterType = filterType
        self.frequencyHz = frequencyHz
        self.gainDB = gainDB
        self.bandwidthOctaves = bandwidthOctaves
    }
}

public struct ParametricEQParameters: Equatable, Codable, Sendable {
    public var isBypassed: Bool
    /// Band 0: 80 Hz High-Pass (driven by Bass Boost macro)
    /// Band 1: 300 Hz Low-Shelf (driven by Bass Boost macro)
    /// Band 2: 2000 Hz Vocal Peak (1500–2500 Hz, driven by Vocal Boost macro)
    /// Band 3: Presence / Air Shelf (6000 Hz)
    /// Band 4: Custom Mid Cut (500 Hz)
    public var bands: [EQBandParameters]

    public init(isBypassed: Bool = false, bands: [EQBandParameters] = ParametricEQParameters.defaultBands) {
        self.isBypassed = isBypassed
        self.bands = bands
    }

    public static let defaultBands: [EQBandParameters] = [
        EQBandParameters(id: 0, name: "Low Cut", isEnabled: true, filterType: .highPass, frequencyHz: 80, gainDB: 0, bandwidthOctaves: 0.7),
        EQBandParameters(id: 1, name: "Bass Shelf", isEnabled: true, filterType: .lowShelf, frequencyHz: 300, gainDB: 0, bandwidthOctaves: 0.8),
        EQBandParameters(id: 2, name: "Vocal Boost", isEnabled: true, filterType: .parametric, frequencyHz: 2000, gainDB: 0, bandwidthOctaves: 0.75),
        EQBandParameters(id: 3, name: "Mud Cut", isEnabled: false, filterType: .parametric, frequencyHz: 450, gainDB: 0, bandwidthOctaves: 0.7),
        EQBandParameters(id: 4, name: "Air Shelf", isEnabled: false, filterType: .highShelf, frequencyHz: 8000, gainDB: 0, bandwidthOctaves: 0.8)
    ]
}

public struct CompressorParameters: Equatable, Codable, Sendable {
    public var isBypassed: Bool
    public var thresholdDB: Double
    public var ratio: Double // 4.0 for Stage 1, 8.0 for Stage 2
    public var makeupGainDB: Double
    public var attackMs: Double
    public var releaseMs: Double

    public init(
        isBypassed: Bool = false,
        thresholdDB: Double = -18.0,
        ratio: Double = 4.0,
        makeupGainDB: Double = 0.0,
        attackMs: Double = 10.0,
        releaseMs: Double = 120.0
    ) {
        self.isBypassed = isBypassed
        self.thresholdDB = thresholdDB
        self.ratio = ratio
        self.makeupGainDB = makeupGainDB
        self.attackMs = attackMs
        self.releaseMs = releaseMs
    }
}

// MARK: - Audio Analysis & Metering

public struct AudioAnalysisResult: Equatable, Sendable {
    public let durationSeconds: Double
    public let sampleRate: Double
    public let channelCount: Int
    public let hasVideoTrack: Bool
    public let videoWidth: Double
    public let videoHeight: Double
    public let videoBitrateBps: Double
    public let videoFrameRate: Double
    public let fileSizeBytes: Int64
    public let integratedRMSDB: Double
    public let integratedLUFS: Double
    public let samplePeakDB: Double
    public let percentile98PeakDB: Double
    public let suggestedIntakeCeilingDB: Double
    public let suggestedComp1ThresholdDB: Double
    public let suggestedComp2ThresholdDB: Double
    /// Downsampled min/max pairs in [-1, 1] for waveform rendering.
    public let waveformSamples: [WaveformBin]

    public init(
        durationSeconds: Double,
        sampleRate: Double,
        channelCount: Int,
        hasVideoTrack: Bool,
        videoWidth: Double = 0,
        videoHeight: Double = 0,
        videoBitrateBps: Double = 0,
        videoFrameRate: Double = 30.0,
        fileSizeBytes: Int64 = 0,
        integratedRMSDB: Double,
        integratedLUFS: Double,
        samplePeakDB: Double,
        percentile98PeakDB: Double,
        suggestedIntakeCeilingDB: Double,
        suggestedComp1ThresholdDB: Double,
        suggestedComp2ThresholdDB: Double,
        waveformSamples: [WaveformBin]
    ) {
        self.durationSeconds = durationSeconds
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.hasVideoTrack = hasVideoTrack
        self.videoWidth = videoWidth
        self.videoHeight = videoHeight
        self.videoBitrateBps = videoBitrateBps
        self.videoFrameRate = videoFrameRate
        self.fileSizeBytes = fileSizeBytes
        self.integratedRMSDB = integratedRMSDB
        self.integratedLUFS = integratedLUFS
        self.samplePeakDB = samplePeakDB
        self.percentile98PeakDB = percentile98PeakDB
        self.suggestedIntakeCeilingDB = suggestedIntakeCeilingDB
        self.suggestedComp1ThresholdDB = suggestedComp1ThresholdDB
        self.suggestedComp2ThresholdDB = suggestedComp2ThresholdDB
        self.waveformSamples = waveformSamples
    }
}

public struct WaveformBin: Equatable, Sendable {
    public let min: Float
    public let max: Float

    public init(min: Float, max: Float) {
        self.min = min
        self.max = max
    }
}

public struct ModuleMeterReading: Equatable, Sendable {
    public var inputDB: Double
    public var outputDB: Double

    public init(inputDB: Double = -60.0, outputDB: Double = -60.0) {
        self.inputDB = inputDB
        self.outputDB = outputDB
    }
}

// MARK: - Signal Chain Observable State

private struct PersistedSignalChain: Codable {
    var bassBoost: Double
    var vocalBoost: Double
    var volumeBoost: Double
    var wetDryMix: Double
    var denoiser: DenoiserParameters?
    var intakeLimiter: LimiterParameters
    var parametricEQ: ParametricEQParameters
    var compressorStage1: CompressorParameters
    var finalLimiter: LimiterParameters
    var selectedDenoiserPreset: String?
    var selectedIntakePreset: String
    var selectedEQPreset: String
    var selectedComp1Preset: String
    var selectedFinalPreset: String
}

@MainActor
@Observable
public final class SignalChainState {
    private let defaults: UserDefaults
    private let persistenceKey = "SoundGood.SignalChainState.v1"
    private var isRestoring = false
    public var persistsChanges: Bool

    // Macro Controls (0.0 ... 1.0)
    public var bassBoost: Double = 0.25 {
        didSet {
            guard !isRestoring else { return }
            applyMacrosToEQ()
            saveToDefaults()
        }
    }
    public var vocalBoost: Double = 0.30 {
        didSet {
            guard !isRestoring else { return }
            applyMacrosToEQ()
            saveToDefaults()
        }
    }
    public var volumeBoost: Double = 0.35 {
        didSet {
            guard !isRestoring else { return }
            applyVolumeBoostToCompressors()
            saveToDefaults()
        }
    }
    /// Defaults to 1.0 (100% wet) so effects are heard immediately.
    public var wetDryMix: Double = 1.0 {
        didSet {
            guard !isRestoring else { return }
            saveToDefaults()
        }
    }

    // Baseline values from file scan or selected preset
    public var baselineComp1ThresholdDB: Double = -20.0
    public var baselineIntakeCeilingDB: Double = -6.0
    public var measuredRMSDB: Double = -18.0
    public var measuredPeakDB: Double = -1.0

    // Signal Chain Modules
    public var denoiser = DenoiserParameters() {
        didSet {
            guard !isRestoring else { return }
            saveToDefaults()
        }
    }
    public var intakeLimiter = LimiterParameters(isBypassed: true, ceilingDB: -6.0, attackMs: 0.7, releaseMs: 25.0) {
        didSet {
            guard !isRestoring else { return }
            saveToDefaults()
        }
    }
    public var parametricEQ = ParametricEQParameters() {
        didSet {
            guard !isRestoring else { return }
            saveToDefaults()
        }
    }
    public var compressorStage1 = CompressorParameters(isBypassed: false, thresholdDB: -20.0, ratio: 4.0, makeupGainDB: 2.0, attackMs: 12.0, releaseMs: 140.0) {
        didSet {
            guard !isRestoring else { return }
            saveToDefaults()
        }
    }
    public var finalLimiter = LimiterParameters(isBypassed: false, ceilingDB: -0.3, attackMs: 0.5, releaseMs: 40.0) {
        didSet {
            guard !isRestoring else { return }
            saveToDefaults()
        }
    }

    // Selected Preset Names ("Custom..." when user tweaks manually)
    public var selectedDenoiserPreset: String = "Voice Focus (85%)" {
        didSet {
            guard !isRestoring else { return }
            saveToDefaults()
        }
    }
    public var selectedIntakePreset: String = "Auto Pop-Tamer" {
        didSet {
            guard !isRestoring else { return }
            saveToDefaults()
        }
    }
    public var selectedEQPreset: String = "Voice Cleanup" {
        didSet {
            guard !isRestoring else { return }
            saveToDefaults()
        }
    }
    public var selectedComp1Preset: String = "Gentle 4:1" {
        didSet {
            guard !isRestoring else { return }
            saveToDefaults()
        }
    }
    public var selectedFinalPreset: String = "Broadcast -0.3 dB" {
        didSet {
            guard !isRestoring else { return }
            saveToDefaults()
        }
    }

    // Live speech detection activity from denoiser (0.0 ... 1.0)
    public var denoiserVADActivity: Double = 0.0

    // Live per-module input/output dB meters
    public var meters: [ChainModuleID: ModuleMeterReading] = Dictionary(
        uniqueKeysWithValues: ChainModuleID.allCases.map { ($0, ModuleMeterReading()) }
    )

    public init(defaults: UserDefaults = .standard, persistsChanges: Bool = true) {
        self.defaults = defaults
        self.persistsChanges = persistsChanges
        if let data = defaults.data(forKey: persistenceKey),
           let saved = try? JSONDecoder().decode(PersistedSignalChain.self, from: data) {
            isRestoring = true
            self.bassBoost = saved.bassBoost
            self.vocalBoost = saved.vocalBoost
            self.volumeBoost = saved.volumeBoost
            self.wetDryMix = saved.wetDryMix
            if let d = saved.denoiser { self.denoiser = d }
            self.intakeLimiter = saved.intakeLimiter
            self.parametricEQ = saved.parametricEQ
            self.compressorStage1 = saved.compressorStage1
            self.finalLimiter = saved.finalLimiter
            if let dp = saved.selectedDenoiserPreset { self.selectedDenoiserPreset = dp }
            self.selectedIntakePreset = saved.selectedIntakePreset
            self.selectedEQPreset = saved.selectedEQPreset
            self.selectedComp1Preset = saved.selectedComp1Preset
            self.selectedFinalPreset = saved.selectedFinalPreset
            isRestoring = false
        } else {
            applyMacrosToEQ()
            applyVolumeBoostToCompressors()
        }
    }

    private func saveToDefaults() {
        guard persistsChanges else { return }
        let snapshot = PersistedSignalChain(
            bassBoost: bassBoost,
            vocalBoost: vocalBoost,
            volumeBoost: volumeBoost,
            wetDryMix: wetDryMix,
            denoiser: denoiser,
            intakeLimiter: intakeLimiter,
            parametricEQ: parametricEQ,
            compressorStage1: compressorStage1,
            finalLimiter: finalLimiter,
            selectedDenoiserPreset: selectedDenoiserPreset,
            selectedIntakePreset: selectedIntakePreset,
            selectedEQPreset: selectedEQPreset,
            selectedComp1Preset: selectedComp1Preset,
            selectedFinalPreset: selectedFinalPreset
        )
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: persistenceKey)
        }
    }

    public func configureFromAnalysis(_ analysis: AudioAnalysisResult) {
        measuredRMSDB = analysis.integratedRMSDB
        measuredPeakDB = analysis.samplePeakDB
        baselineIntakeCeilingDB = analysis.suggestedIntakeCeilingDB
        baselineComp1ThresholdDB = analysis.suggestedComp1ThresholdDB

        intakeLimiter.ceilingDB = analysis.suggestedIntakeCeilingDB
        // Set Limiter input gain to match the detected peak headroom (e.g. -6.0 dB peak -> +6.0 dB input gain)
        finalLimiter.inputGainDB = max(-12.0, min(36.0, -analysis.samplePeakDB))

        if !compressorStage1.isBypassed {
            applyVolumeBoostToCompressors()
        }
    }

    public func applyMacrosToEQ() {
        guard parametricEQ.bands.count >= 3 else { return }
        // Bass Boost: 80 Hz high-pass enabled + 300 Hz low-shelf 0 ... +6.5 dB
        parametricEQ.bands[0].isEnabled = true
        parametricEQ.bands[0].frequencyHz = 80.0
        parametricEQ.bands[1].isEnabled = true
        parametricEQ.bands[1].frequencyHz = 300.0
        parametricEQ.bands[1].gainDB = bassBoost * 6.5

        // Vocal Boost: 1500–2500 Hz (centered 2000 Hz) 0 ... +6.5 dB
        parametricEQ.bands[2].isEnabled = true
        parametricEQ.bands[2].frequencyHz = 2000.0
        parametricEQ.bands[2].gainDB = vocalBoost * 6.5
    }

    public func applyVolumeBoostToCompressors() {
        // Volume Boost lowers Stage 1 (4:1) threshold progressively
        // and computes makeup gain matching output RMS to input RMS.
        let stage1Drop = volumeBoost * 16.0
        let t1 = max(-45.0, min(-2.0, baselineComp1ThresholdDB - stage1Drop))

        let over1RMS = max(0.0, measuredRMSDB - t1)
        let gr1RMS = over1RMS * (1.0 - (1.0 / max(1.0, compressorStage1.ratio)))
        let makeup1 = min(18.0, max(0.0, gr1RMS))

        compressorStage1.thresholdDB = t1
        compressorStage1.makeupGainDB = makeup1
    }

    public func resetMeters() {
        for id in ChainModuleID.allCases {
            meters[id] = ModuleMeterReading()
        }
    }
}
