import Foundation

public struct ModulePreset<Parameters: Codable & Equatable & Sendable>: Identifiable, Codable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let parameters: Parameters
    public let isFactory: Bool

    public init(name: String, parameters: Parameters, isFactory: Bool = true) {
        self.name = name
        self.parameters = parameters
        self.isFactory = isFactory
    }
}

@MainActor
public final class PresetStore {
    public static let customOptionName = "Custom..."

    private let defaults: UserDefaults
    private let userPresetsKey = "SoundGood.UserPresets.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Factory Presets

    public let denoiserPresets: [ModulePreset<DenoiserParameters>] = [
        ModulePreset(name: "Voice Focus (85%)", parameters: DenoiserParameters(wetDryMix: 0.85, maxAttenuationDB: -24.0, vadThreshold: 0.15, outputGainDB: 0.0, stereoLinked: true)),
        ModulePreset(name: "Gentle Cleanup (60%)", parameters: DenoiserParameters(wetDryMix: 0.60, maxAttenuationDB: -15.0, vadThreshold: 0.05, outputGainDB: 0.0, stereoLinked: true)),
        ModulePreset(name: "Heavy Suppression (100%)", parameters: DenoiserParameters(wetDryMix: 1.0, maxAttenuationDB: -36.0, vadThreshold: 0.25, outputGainDB: 1.0, stereoLinked: true)),
        ModulePreset(name: "Subtle Studio (-12 dB)", parameters: DenoiserParameters(wetDryMix: 0.70, maxAttenuationDB: -12.0, vadThreshold: 0.10, outputGainDB: 0.0, stereoLinked: true)),
        ModulePreset(name: "Bypassed", parameters: DenoiserParameters(isBypassed: true))
    ]

    public let intakeLimiterPresets: [ModulePreset<LimiterParameters>] = [
        ModulePreset(name: "Auto Pop-Tamer", parameters: LimiterParameters(ceilingDB: -6.0, attackMs: 0.7, releaseMs: 25.0)),
        ModulePreset(name: "Gentle De-Spike (-3 dB)", parameters: LimiterParameters(ceilingDB: -3.0, attackMs: 1.0, releaseMs: 35.0)),
        ModulePreset(name: "Aggressive Clamp (-10 dB)", parameters: LimiterParameters(ceilingDB: -10.0, attackMs: 0.4, releaseMs: 20.0)),
        ModulePreset(name: "Bypassed", parameters: LimiterParameters(isBypassed: true, ceilingDB: -0.3, attackMs: 1.0, releaseMs: 30.0))
    ]

    public let eqPresets: [ModulePreset<ParametricEQParameters>] = [
        ModulePreset(name: "Voice Cleanup", parameters: ParametricEQParameters(bands: [
            EQBandParameters(id: 0, name: "Low Cut", isEnabled: true, filterType: .highPass, frequencyHz: 80, gainDB: 0, bandwidthOctaves: 0.7),
            EQBandParameters(id: 1, name: "Bass Shelf", isEnabled: true, filterType: .lowShelf, frequencyHz: 300, gainDB: 1.5, bandwidthOctaves: 0.8),
            EQBandParameters(id: 2, name: "Vocal Boost", isEnabled: true, filterType: .parametric, frequencyHz: 2000, gainDB: 2.0, bandwidthOctaves: 0.75),
            EQBandParameters(id: 3, name: "Mud Cut", isEnabled: true, filterType: .parametric, frequencyHz: 450, gainDB: -1.5, bandwidthOctaves: 0.7),
            EQBandParameters(id: 4, name: "Air Shelf", isEnabled: false, filterType: .highShelf, frequencyHz: 8000, gainDB: 0, bandwidthOctaves: 0.8)
        ])),
        ModulePreset(name: "Warm Podcast", parameters: ParametricEQParameters(bands: [
            EQBandParameters(id: 0, name: "Low Cut", isEnabled: true, filterType: .highPass, frequencyHz: 80, gainDB: 0, bandwidthOctaves: 0.7),
            EQBandParameters(id: 1, name: "Bass Shelf", isEnabled: true, filterType: .lowShelf, frequencyHz: 300, gainDB: 3.5, bandwidthOctaves: 0.8),
            EQBandParameters(id: 2, name: "Vocal Boost", isEnabled: true, filterType: .parametric, frequencyHz: 2000, gainDB: 2.5, bandwidthOctaves: 0.75),
            EQBandParameters(id: 3, name: "Mud Cut", isEnabled: true, filterType: .parametric, frequencyHz: 450, gainDB: -2.0, bandwidthOctaves: 0.7),
            EQBandParameters(id: 4, name: "Air Shelf", isEnabled: true, filterType: .highShelf, frequencyHz: 8000, gainDB: 1.5, bandwidthOctaves: 0.8)
        ])),
        ModulePreset(name: "Crisp Dialogue", parameters: ParametricEQParameters(bands: [
            EQBandParameters(id: 0, name: "Low Cut", isEnabled: true, filterType: .highPass, frequencyHz: 100, gainDB: 0, bandwidthOctaves: 0.7),
            EQBandParameters(id: 1, name: "Bass Shelf", isEnabled: true, filterType: .lowShelf, frequencyHz: 300, gainDB: -1.0, bandwidthOctaves: 0.8),
            EQBandParameters(id: 2, name: "Vocal Boost", isEnabled: true, filterType: .parametric, frequencyHz: 2100, gainDB: 4.0, bandwidthOctaves: 0.75),
            EQBandParameters(id: 3, name: "Mud Cut", isEnabled: true, filterType: .parametric, frequencyHz: 400, gainDB: -2.5, bandwidthOctaves: 0.7),
            EQBandParameters(id: 4, name: "Air Shelf", isEnabled: true, filterType: .highShelf, frequencyHz: 7500, gainDB: 2.5, bandwidthOctaves: 0.8)
        ])),
        ModulePreset(name: "Flat", parameters: ParametricEQParameters())
    ]

    public let comp1Presets: [ModulePreset<CompressorParameters>] = [
        ModulePreset(name: "Gentle 4:1", parameters: CompressorParameters(thresholdDB: -20.0, ratio: 4.0, makeupGainDB: 2.0, attackMs: 12.0, releaseMs: 140.0)),
        ModulePreset(name: "Tighter 4:1", parameters: CompressorParameters(thresholdDB: -26.0, ratio: 4.0, makeupGainDB: 4.5, attackMs: 6.0, releaseMs: 90.0)),
        ModulePreset(name: "Broadcast 4:1", parameters: CompressorParameters(thresholdDB: -30.0, ratio: 4.0, makeupGainDB: 6.0, attackMs: 4.0, releaseMs: 75.0))
    ]

    public let finalLimiterPresets: [ModulePreset<LimiterParameters>] = [
        ModulePreset(name: "Broadcast -0.3 dB", parameters: LimiterParameters(ceilingDB: -0.3, attackMs: 0.5, releaseMs: 40.0)),
        ModulePreset(name: "Streaming -1.0 dB", parameters: LimiterParameters(ceilingDB: -1.0, attackMs: 0.8, releaseMs: 50.0)),
        ModulePreset(name: "Hot -0.1 dB", parameters: LimiterParameters(ceilingDB: -0.1, attackMs: 0.3, releaseMs: 30.0))
    ]
}
