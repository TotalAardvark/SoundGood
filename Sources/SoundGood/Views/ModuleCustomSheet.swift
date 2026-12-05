import SoundGoodCore
import SwiftUI

struct ModuleCustomSheet: View {
    let moduleID: ChainModuleID
    @Bindable var state: SignalChainState
    let onParamsChanged: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(moduleID.displayName)
                        .font(.title2.bold())
                    Text("Granular Controls & Live Metering")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }

            Divider()

            HStack(alignment: .top, spacing: 20) {
                // Live Input / Output Green-Yellow-Blue dB Meter
                VStack(spacing: 6) {
                    DualDBMeterView(reading: state.meters[moduleID] ?? ModuleMeterReading())
                    Text("dBFS")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                // Module-specific granular controls
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch moduleID {
                        case .denoiser:
                            denoiserControls
                        case .intakeLimiter:
                            intakeLimiterControls
                        case .parametricEQ:
                            parametricEQControls
                        case .compressorStage1:
                            compressorControls
                        case .finalLimiter:
                            finalLimiterControls
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(20)
        .frame(width: moduleID == .parametricEQ ? 840 : 560, height: 380)
    }

    // MARK: - Voice Denoiser (RNNoise)

    private var denoiserControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Bypass Voice Denoiser", isOn: Binding(
                get: { state.denoiser.isBypassed },
                set: {
                    state.denoiser.isBypassed = $0
                    state.selectedDenoiserPreset = PresetStore.customOptionName
                    onParamsChanged()
                }
            ))

            // Speech Presence live VAD meter
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Speech Activity")
                        .font(.caption.weight(.medium))
                    Spacer()
                    HStack(spacing: 4) {
                        Circle()
                            .fill(state.denoiserVADActivity > 0.15 ? Color.green : Color.secondary.opacity(0.4))
                            .frame(width: 8, height: 8)
                        Text(String(format: "%d%%", Int(state.denoiserVADActivity * 100)))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(state.denoiserVADActivity > 0.15 ? Color.green : Color.secondary)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.secondary.opacity(0.2))
                        RoundedRectangle(cornerRadius: 3)
                            .fill(LinearGradient(colors: [.teal, .green], startPoint: .leading, endPoint: .trailing))
                            .frame(width: geo.size.width * CGFloat(max(0.0, min(1.0, state.denoiserVADActivity))))
                    }
                }
                .frame(height: 6)
            }
            .padding(.vertical, 2)

            sliderRow(
                title: "Denoise Mix (Wet/Dry)",
                value: Binding(
                    get: { state.denoiser.wetDryMix * 100.0 },
                    set: {
                        state.denoiser.wetDryMix = $0 / 100.0
                        state.selectedDenoiserPreset = PresetStore.customOptionName
                        onParamsChanged()
                    }
                ),
                range: 0.0 ... 100.0,
                unit: "%",
                decimals: 0
            )

            sliderRow(
                title: "Max Attenuation (Noise Floor Clamp)",
                value: Binding(
                    get: { state.denoiser.maxAttenuationDB },
                    set: {
                        state.denoiser.maxAttenuationDB = $0
                        state.selectedDenoiserPreset = PresetStore.customOptionName
                        onParamsChanged()
                    }
                ),
                range: -40.0 ... -6.0,
                unit: "dB",
                decimals: 1
            )

            sliderRow(
                title: "Speech Sensitivity (VAD Threshold)",
                value: Binding(
                    get: { state.denoiser.vadThreshold * 100.0 },
                    set: {
                        state.denoiser.vadThreshold = $0 / 100.0
                        state.selectedDenoiserPreset = PresetStore.customOptionName
                        onParamsChanged()
                    }
                ),
                range: 0.0 ... 50.0,
                unit: "%",
                decimals: 0
            )

            sliderRow(
                title: "Makeup Gain",
                value: Binding(
                    get: { state.denoiser.outputGainDB },
                    set: {
                        state.denoiser.outputGainDB = $0
                        state.selectedDenoiserPreset = PresetStore.customOptionName
                        onParamsChanged()
                    }
                ),
                range: -12.0 ... 12.0,
                unit: "dB",
                decimals: 1
            )

            Toggle("Link Stereo Channels (Voice Centered)", isOn: Binding(
                get: { state.denoiser.stereoLinked },
                set: {
                    state.denoiser.stereoLinked = $0
                    state.selectedDenoiserPreset = PresetStore.customOptionName
                    onParamsChanged()
                }
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - Intake Limiter

    private var intakeLimiterControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Bypass Intake Limiter", isOn: Binding(
                get: { state.intakeLimiter.isBypassed },
                set: {
                    state.intakeLimiter.isBypassed = $0
                    state.selectedIntakePreset = PresetStore.customOptionName
                    onParamsChanged()
                }
            ))

            sliderRow(
                title: "Input Gain",
                value: Binding(
                    get: { state.intakeLimiter.inputGainDB },
                    set: {
                        state.intakeLimiter.inputGainDB = $0
                        state.selectedIntakePreset = PresetStore.customOptionName
                        onParamsChanged()
                    }
                ),
                range: -12.0 ... 18.0,
                unit: "dB"
            )

            sliderRow(
                title: "Outlier Ceiling",
                value: Binding(
                    get: { state.intakeLimiter.ceilingDB },
                    set: {
                        state.intakeLimiter.ceilingDB = $0
                        state.selectedIntakePreset = PresetStore.customOptionName
                        onParamsChanged()
                    }
                ),
                range: -24.0 ... -0.3,
                unit: "dB"
            )

            sliderRow(
                title: "Attack",
                value: Binding(
                    get: { state.intakeLimiter.attackMs },
                    set: {
                        state.intakeLimiter.attackMs = $0
                        state.selectedIntakePreset = PresetStore.customOptionName
                        onParamsChanged()
                    }
                ),
                range: 0.2 ... 15.0,
                unit: "ms"
            )

            sliderRow(
                title: "Release",
                value: Binding(
                    get: { state.intakeLimiter.releaseMs },
                    set: {
                        state.intakeLimiter.releaseMs = $0
                        state.selectedIntakePreset = PresetStore.customOptionName
                        onParamsChanged()
                    }
                ),
                range: 5.0 ... 100.0,
                unit: "ms"
            )
        }
    }

    // MARK: - Parametric EQ

    private var parametricEQControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Bypass Parametric EQ", isOn: Binding(
                get: { state.parametricEQ.isBypassed },
                set: {
                    state.parametricEQ.isBypassed = $0
                    state.selectedEQPreset = PresetStore.customOptionName
                    onParamsChanged()
                }
            ))

            HStack(alignment: .top, spacing: 12) {
                ForEach(state.parametricEQ.bands.indices, id: \.self) { idx in
                    let band = state.parametricEQ.bands[idx]
                    let isBandActive = !state.parametricEQ.isBypassed && band.isEnabled

                    VStack(spacing: 10) {
                        // On/Off checkbox
                        Toggle("", isOn: Binding(
                            get: { state.parametricEQ.bands[idx].isEnabled },
                            set: {
                                state.parametricEQ.bands[idx].isEnabled = $0
                                state.selectedEQPreset = PresetStore.customOptionName
                                onParamsChanged()
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.checkbox)

                        // Title
                        Text(eqBandTitle(for: band.name))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)

                        // Freq knob
                        EQKnobView(
                            label: "Freq",
                            valueText: formatFreq(band.frequencyHz),
                            normalizedValue: Binding(
                                get: { freqToNormalized(state.parametricEQ.bands[idx].frequencyHz) },
                                set: {
                                    state.parametricEQ.bands[idx].frequencyHz = normalizedToFreq($0)
                                    state.selectedEQPreset = PresetStore.customOptionName
                                    onParamsChanged()
                                }
                            ),
                            accentColor: .orange,
                            isEnabled: isBandActive
                        )

                        // Gain knob (empty for highPass / Low Cut)
                        if band.filterType != .highPass {
                            EQKnobView(
                                label: "Gain",
                                valueText: String(format: "%+.1f dB", band.gainDB),
                                normalizedValue: Binding(
                                    get: { (state.parametricEQ.bands[idx].gainDB + 12.0) / 24.0 },
                                    set: {
                                        state.parametricEQ.bands[idx].gainDB = ($0 * 24.0) - 12.0
                                        state.selectedEQPreset = PresetStore.customOptionName
                                        onParamsChanged()
                                    }
                                ),
                                accentColor: .orange,
                                isEnabled: isBandActive
                            )
                        } else {
                            Color.clear
                                .frame(height: 82)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 6)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func eqBandTitle(for name: String) -> String {
        switch name {
        case "Bass Shelf": return "Bass Boost"
        case "Air Shelf": return "Air"
        default: return name
        }
    }

    private func freqToNormalized(_ hz: Double) -> Double {
        let minLog = log(30.0)
        let maxLog = log(14000.0)
        let clamped = max(30.0, min(14000.0, hz))
        return (log(clamped) - minLog) / (maxLog - minLog)
    }

    private func normalizedToFreq(_ norm: Double) -> Double {
        let minLog = log(30.0)
        let maxLog = log(14000.0)
        let clamped = max(0.0, min(1.0, norm))
        return exp(minLog + clamped * (maxLog - minLog))
    }

    private func formatFreq(_ hz: Double) -> String {
        if hz >= 1000.0 {
            return String(format: "%.1fk", hz / 1000.0)
        }
        return "\(Int(hz.rounded())) Hz"
    }

    // MARK: - Compressor (4:1)

    private var compressorControls: some View {
        let getParams: () -> CompressorParameters = {
            state.compressorStage1
        }
        let setParams: (CompressorParameters) -> Void = { updated in
            state.compressorStage1 = updated
            state.selectedComp1Preset = PresetStore.customOptionName
            onParamsChanged()
        }

        return VStack(alignment: .leading, spacing: 12) {
            Toggle("Bypass Compressor (4:1)", isOn: Binding(
                get: { getParams().isBypassed },
                set: { var p = getParams(); p.isBypassed = $0; setParams(p) }
            ))

            sliderRow(
                title: "Threshold",
                value: Binding(
                    get: { getParams().thresholdDB },
                    set: { var p = getParams(); p.thresholdDB = $0; setParams(p) }
                ),
                range: -45.0 ... -1.0,
                unit: "dB"
            )

            sliderRow(
                title: "Makeup Gain",
                value: Binding(
                    get: { getParams().makeupGainDB },
                    set: { var p = getParams(); p.makeupGainDB = $0; setParams(p) }
                ),
                range: 0.0 ... 20.0,
                unit: "dB"
            )

            sliderRow(
                title: "Ratio",
                value: Binding(
                    get: { getParams().ratio },
                    set: { var p = getParams(); p.ratio = $0; setParams(p) }
                ),
                range: 1.5 ... 16.0,
                unit: ":1"
            )

            sliderRow(
                title: "Attack",
                value: Binding(
                    get: { getParams().attackMs },
                    set: { var p = getParams(); p.attackMs = $0; setParams(p) }
                ),
                range: 0.5 ... 80.0,
                unit: "ms"
            )

            sliderRow(
                title: "Release",
                value: Binding(
                    get: { getParams().releaseMs },
                    set: { var p = getParams(); p.releaseMs = $0; setParams(p) }
                ),
                range: 10.0 ... 500.0,
                unit: "ms"
            )
        }
    }

    // MARK: - Final Limiter

    private var finalLimiterControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Bypass Final Limiter", isOn: Binding(
                get: { state.finalLimiter.isBypassed },
                set: {
                    state.finalLimiter.isBypassed = $0
                    state.selectedFinalPreset = PresetStore.customOptionName
                    onParamsChanged()
                }
            ))

            sliderRow(
                title: "Input Gain",
                value: Binding(
                    get: { state.finalLimiter.inputGainDB },
                    set: {
                        state.finalLimiter.inputGainDB = $0
                        state.selectedFinalPreset = PresetStore.customOptionName
                        onParamsChanged()
                    }
                ),
                range: -12.0 ... 36.0,
                unit: "dB"
            )

            sliderRow(
                title: "Hard Ceiling",
                value: Binding(
                    get: { state.finalLimiter.ceilingDB },
                    set: {
                        state.finalLimiter.ceilingDB = $0
                        state.selectedFinalPreset = PresetStore.customOptionName
                        onParamsChanged()
                    }
                ),
                range: -6.0 ... -0.1,
                unit: "dB"
            )

            sliderRow(
                title: "Attack",
                value: Binding(
                    get: { state.finalLimiter.attackMs },
                    set: {
                        state.finalLimiter.attackMs = $0
                        state.selectedFinalPreset = PresetStore.customOptionName
                        onParamsChanged()
                    }
                ),
                range: 0.1 ... 10.0,
                unit: "ms"
            )

            sliderRow(
                title: "Release",
                value: Binding(
                    get: { state.finalLimiter.releaseMs },
                    set: {
                        state.finalLimiter.releaseMs = $0
                        state.selectedFinalPreset = PresetStore.customOptionName
                        onParamsChanged()
                    }
                ),
                range: 5.0 ... 150.0,
                unit: "ms"
            )
        }
    }

    private func sliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        unit: String,
        decimals: Int = 1
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                Spacer()
                Text(String(format: "%.\(decimals)f %@", value.wrappedValue, unit))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }
}
