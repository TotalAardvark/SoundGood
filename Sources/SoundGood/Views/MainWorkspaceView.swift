import AppKit
import AVKit
import SoundGoodCore
import SwiftUI
import UniformTypeIdentifiers

struct MainWorkspaceView: View {
    @State private var chainState = SignalChainState()
    @State private var presetStore = PresetStore()
    @State private var exportOptionsStore = ExportOptionsStore()
    @State private var audioEngine: AudioChainEngine?

    @State private var sourceURL: URL?
    @State private var analysis: AudioAnalysisResult?
    @State private var videoPlayer: AVPlayer?
    @State private var isAnalyzing = false
    @State private var errorMessage: String?

    @State private var selectedCustomModule: ChainModuleID?
    @State private var showExportScreen = false
    @State private var isExporting = false
    @State private var exportProgress: Double = 0.0
    @State private var exportStatusMessage: String?
    @State private var isDropTargeted = false
    @State private var keyMonitor: Any?

    private var engine: AudioChainEngine {
        if let audioEngine { return audioEngine }
        let created = AudioChainEngine(state: chainState)
        return created
    }

    var body: some View {
        Group {
            if showExportScreen, let sourceURL {
                ExportOptionsView(
                    sourceURL: sourceURL,
                    analysis: analysis,
                    optionsStore: exportOptionsStore,
                    isExporting: isExporting,
                    exportProgress: exportProgress,
                    exportMessage: exportStatusMessage,
                    onBack: {
                        exportStatusMessage = nil
                        showExportScreen = false
                    },
                    onConfirmExport: { destinationURL in
                        runExport(sourceURL: sourceURL, destinationURL: destinationURL)
                    }
                )
            } else {
                editorScreen
            }
        }
        .onAppear {
            if audioEngine == nil {
                audioEngine = AudioChainEngine(state: chainState)
            }
            if keyMonitor == nil {
                keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard event.keyCode == 49,
                          event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                          sourceURL != nil,
                          analysis != nil,
                          !showExportScreen else {
                        return event
                    }
                    if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
                        return event
                    }
                    togglePlayback()
                    return nil
                }
            }
        }
        .onDisappear {
            if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
                self.keyMonitor = nil
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .sheet(item: $selectedCustomModule) { moduleID in
            ModuleCustomSheet(moduleID: moduleID, state: chainState) {
                audioEngine?.syncParameters()
            }
        }
    }

    // MARK: - Main Editor Screen

    private var editorScreen: some View {
        VStack(spacing: 0) {
            topHeaderBar
            Divider()

            if let analysis {
                ScrollView {
                    VStack(spacing: 16) {
                        mediaAndWaveformSection(analysis: analysis)
                        macroControlDeck
                        signalChainStrip
                    }
                    .padding(18)
                }
            } else {
                emptyDropZone
            }

            Divider()
            bottomFooterBar
        }
    }

    private var topHeaderBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.badge.magnifyingglass")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
            Text("SoundGood")
                .font(.title3.bold())

            if let sourceURL {
                Text("• \(sourceURL.lastPathComponent)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            if let analysis {
                HStack(spacing: 10) {
                    telemetryBadge(label: "RMS", value: String(format: "%.1f dB", analysis.integratedRMSDB))
                    telemetryBadge(label: "LUFS", value: String(format: "%.1f", analysis.integratedLUFS))
                    telemetryBadge(label: "PEAK", value: String(format: "%.1f dB", analysis.samplePeakDB))
                }
            }

            Button("Open File...") {
                openFileDialog()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func telemetryBadge(label: String, value: String) -> some View {
        VStack(spacing: 1) {
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
    }

    private var emptyDropZone: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor : Color.white.opacity(0.2),
                        style: StrokeStyle(lineWidth: 2, dash: [8, 6])
                    )
                    .frame(maxWidth: 540, maxHeight: 260)

                VStack(spacing: 12) {
                    if isAnalyzing {
                        ProgressView("Scanning audio & building waveform...")
                    } else {
                        Image(systemName: "arrow.down.doc")
                            .font(.system(size: 42))
                            .foregroundStyle(Color.accentColor)
                        Text("Drop a Video or Audio File Here")
                            .font(.title3.weight(.semibold))
                        Text("Supports .mp4, .mov, .m4v, .m4a, .wav, .mp3, .aiff")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Choose File...") {
                            openFileDialog()
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func mediaAndWaveformSection(analysis: AudioAnalysisResult) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                if analysis.hasVideoTrack, let videoPlayer {
                    let aspect = (analysis.videoWidth > 0 && analysis.videoHeight > 0)
                        ? (analysis.videoWidth / analysis.videoHeight)
                        : (16.0 / 9.0)
                    let previewHeight: CGFloat = 110
                    let previewWidth = previewHeight * aspect

                    CleanVideoPlayerView(player: videoPlayer)
                        .allowsHitTesting(false)
                        .frame(width: previewWidth, height: previewHeight)
                        .background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                WaveformView(
                    bins: analysis.waveformSamples,
                    currentTime: audioEngine?.currentTimeSeconds ?? 0,
                    duration: analysis.durationSeconds,
                    intakeCeilingDB: chainState.intakeLimiter.ceilingDB,
                    onSeek: { target in
                        seekPlayback(to: target)
                    }
                )
            }

            // Transport Bar
            HStack(spacing: 14) {
                Button {
                    togglePlayback()
                } label: {
                    Image(systemName: (audioEngine?.isPlaying ?? false) ? "pause.fill" : "play.fill")
                        .frame(width: 28, height: 24)
                }
                .buttonStyle(.borderedProminent)

                Text(formatTime(audioEngine?.currentTimeSeconds ?? 0))
                    .font(.system(.caption, design: .monospaced))
                Text("/")
                    .foregroundStyle(.secondary)
                Text(formatTime(analysis.durationSeconds))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)

                Spacer()
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - 3-Stage Signal Chain Strip

    private var signalChainStrip: some View {
        HStack(spacing: 10) {
            moduleCard(
                id: .parametricEQ,
                selectedPreset: $chainState.selectedEQPreset,
                presetNames: presetStore.eqPresets.map(\.name)
            ) { presetName in
                if let p = presetStore.eqPresets.first(where: { $0.name == presetName }) {
                    var updated = p.parameters
                    updated.isBypassed = chainState.parametricEQ.isBypassed
                    chainState.parametricEQ = updated
                    audioEngine?.syncParameters()
                }
            }

            Image(systemName: "arrow.right")
                .foregroundStyle(.secondary)

            moduleCard(
                id: .compressorStage1,
                selectedPreset: $chainState.selectedComp1Preset,
                presetNames: presetStore.comp1Presets.map(\.name)
            ) { presetName in
                if let p = presetStore.comp1Presets.first(where: { $0.name == presetName }) {
                    var updated = p.parameters
                    updated.isBypassed = chainState.compressorStage1.isBypassed
                    chainState.compressorStage1 = updated
                    audioEngine?.syncParameters()
                }
            }

            Image(systemName: "arrow.right")
                .foregroundStyle(.secondary)

            moduleCard(
                id: .finalLimiter,
                selectedPreset: $chainState.selectedFinalPreset,
                presetNames: presetStore.finalLimiterPresets.map(\.name)
            ) { presetName in
                if let p = presetStore.finalLimiterPresets.first(where: { $0.name == presetName }) {
                    var updated = p.parameters
                    updated.inputGainDB = chainState.finalLimiter.inputGainDB
                    updated.isBypassed = chainState.finalLimiter.isBypassed
                    chainState.finalLimiter = updated
                    audioEngine?.syncParameters()
                }
            }
        }
        .containerRelativeFrame(.horizontal) { width, _ in
            max(360, (width - 36) * 0.75)
        }
        .frame(maxWidth: .infinity)
    }

    private func moduleCard(
        id: ChainModuleID,
        selectedPreset: Binding<String>,
        presetNames: [String],
        onSelectPreset: @escaping (String) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    toggleModuleBypass(id)
                } label: {
                    Image(systemName: "power")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isModuleBypassed(id) ? Color.secondary : Color.orange)
                }
                .buttonStyle(.plain)
                .help(isModuleBypassed(id) ? "Enable \(id.shortName)" : "Bypass \(id.shortName)")

                Button {
                    selectedCustomModule = id
                } label: {
                    Text(id.shortName)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Picker("", selection: Binding(
                get: { selectedPreset.wrappedValue },
                set: { newVal in
                    if newVal == PresetStore.customOptionName {
                        selectedPreset.wrappedValue = newVal
                        selectedCustomModule = id
                    } else {
                        selectedPreset.wrappedValue = newVal
                        onSelectPreset(newVal)
                    }
                }
            )) {
                ForEach(presetNames, id: \.self) { name in
                    Text(name).tag(name)
                }
                Divider()
                Text(PresetStore.customOptionName).tag(PresetStore.customOptionName)
            }
            .labelsHidden()
            .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture {
            selectedCustomModule = id
        }
    }

    private func isModuleBypassed(_ id: ChainModuleID) -> Bool {
        switch id {
        case .intakeLimiter: return chainState.intakeLimiter.isBypassed
        case .parametricEQ: return chainState.parametricEQ.isBypassed
        case .compressorStage1: return chainState.compressorStage1.isBypassed
        case .finalLimiter: return chainState.finalLimiter.isBypassed
        }
    }

    private func toggleModuleBypass(_ id: ChainModuleID) {
        switch id {
        case .intakeLimiter: chainState.intakeLimiter.isBypassed.toggle()
        case .parametricEQ: chainState.parametricEQ.isBypassed.toggle()
        case .compressorStage1: chainState.compressorStage1.isBypassed.toggle()
        case .finalLimiter: chainState.finalLimiter.isBypassed.toggle()
        }
        audioEngine?.syncParameters()
    }

    // MARK: - 4 Macro Controls

    private var macroControlDeck: some View {
        HStack(spacing: 14) {
            MacroKnobView(
                title: "Bass Boost",
                subtitle: "80Hz Cut + 300Hz Shelf",
                value: $chainState.bassBoost,
                accentColor: .orange
            ) {
                chainState.selectedEQPreset = PresetStore.customOptionName
                audioEngine?.syncParameters()
            }

            MacroKnobView(
                title: "Vocal Boost",
                subtitle: "1.5–2.5 kHz Presence",
                value: $chainState.vocalBoost,
                accentColor: .cyan
            ) {
                chainState.selectedEQPreset = PresetStore.customOptionName
                audioEngine?.syncParameters()
            }

            MacroKnobView(
                title: "Volume Boost",
                subtitle: "4:1 Comp & Makeup",
                value: $chainState.volumeBoost,
                accentColor: .green
            ) {
                audioEngine?.syncParameters()
            }

            MacroKnobView(
                title: "Wet / Dry",
                subtitle: "Click to Toggle",
                value: $chainState.wetDryMix,
                accentColor: .purple,
                onTap: {
                    chainState.wetDryMix = chainState.wetDryMix > 0.5 ? 0.0 : 1.0
                    audioEngine?.syncParameters()
                }
            ) {
                audioEngine?.syncParameters()
            }
        }
    }

    // MARK: - Bottom Footer (Shared Export Button Geometry)

    private var bottomFooterBar: some View {
        HStack {
            Text(analysis == nil ? "Open or drop a media file to begin" : "Ready to export")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                audioEngine?.pause()
                videoPlayer?.pause()
                showExportScreen = true
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
                    .frame(width: 130, height: 28)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(sourceURL == nil || analysis == nil)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - Actions

    private func openFileDialog() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .audio, .wav, .mp3, .mpeg4Audio, .aiff]
        if panel.runModal() == .OK, let url = panel.url {
            loadMedia(url: url)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            guard let data = item as? Data,
                  let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
            Task { @MainActor in
                loadMedia(url: url)
            }
        }
        return true
    }

    private func loadMedia(url: URL) {
        audioEngine?.stop()
        videoPlayer?.pause()
        videoPlayer = nil
        sourceURL = url
        analysis = nil
        errorMessage = nil
        isAnalyzing = true

        Task { @MainActor in
            do {
                let result = try await AudioAnalyzer.analyze(url: url)
                chainState.configureFromAnalysis(result)
                exportOptionsStore.configureForInput(hasVideoTrack: result.hasVideoTrack)

                if audioEngine == nil {
                    audioEngine = AudioChainEngine(state: chainState)
                }
                try await audioEngine?.load(url: url)

                if result.hasVideoTrack {
                    let player = AVPlayer(url: url)
                    player.isMuted = true
                    videoPlayer = player
                }
                analysis = result
            } catch {
                errorMessage = error.localizedDescription
            }
            isAnalyzing = false
        }
    }

    private func togglePlayback() {
        guard let audioEngine else { return }
        if audioEngine.isPlaying {
            audioEngine.pause()
            videoPlayer?.pause()
        } else {
            if let videoPlayer {
                let time = CMTime(seconds: audioEngine.currentTimeSeconds, preferredTimescale: 600)
                videoPlayer.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
                videoPlayer.play()
            }
            audioEngine.play()
        }
    }

    private func seekPlayback(to seconds: Double) {
        audioEngine?.seek(to: seconds)
        if let videoPlayer {
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            videoPlayer.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    private func runExport(sourceURL: URL, destinationURL: URL? = nil) {
        guard let audioEngine else { return }
        isExporting = true
        exportProgress = 0.0
        exportStatusMessage = "Rendering audio & exporting..."
        let settings = exportOptionsStore.currentSettings
        let saveFolder = exportOptionsStore.selectedSaveFolderPath

        Task { @MainActor in
            do {
                let outputURL = try await VideoExporter.export(
                    sourceURL: sourceURL,
                    destinationURL: destinationURL,
                    saveFolderPath: saveFolder,
                    settings: settings,
                    engine: audioEngine,
                    onProgress: { progress in
                        Task { @MainActor in
                            exportProgress = progress
                        }
                    }
                )
                exportOptionsStore.commitUsedSettings()
                exportStatusMessage = "Exported to \(outputURL.lastPathComponent)"
            } catch {
                exportStatusMessage = "Error: \(error.localizedDescription)"
            }
            isExporting = false
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct CleanVideoPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}
