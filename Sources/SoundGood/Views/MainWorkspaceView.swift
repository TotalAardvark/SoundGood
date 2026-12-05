import AppKit
import AVKit
import SoundGoodCore
import SwiftUI
import UniformTypeIdentifiers

struct MainWorkspaceView: View {
    @State private var fallbackChainState = SignalChainState()
    @State private var presetStore = PresetStore()
    @State private var exportOptionsStore = ExportOptionsStore()
    @State private var audioEngine: AudioChainEngine?

    @State private var batchItems: [BatchItem] = []
    @State private var selectedItemID: UUID?
    @State private var videoPlayer: AVPlayer?
    @State private var isAnalyzing = false
    @State private var errorMessage: String?

    @State private var selectedCustomModule: ChainModuleID?
    @State private var showExportScreen = false
    @State private var showExportCompletedSheet = false
    @State private var isExporting = false
    @State private var exportProgress: Double = 0.0
    @State private var exportStatusMessage: String?
    @State private var isDropTargeted = false
    @State private var keyMonitor: Any?

    private var selectedItem: BatchItem? {
        batchItems.first(where: { $0.id == selectedItemID }) ?? batchItems.first
    }

    private var isBatchMode: Bool {
        batchItems.count > 1
    }

    private var chainState: SignalChainState {
        selectedItem?.chainState ?? fallbackChainState
    }

    private var sourceURL: URL? {
        selectedItem?.url
    }

    private var analysis: AudioAnalysisResult? {
        selectedItem?.analysis
    }

    private var allItemsAnalyzed: Bool {
        !batchItems.isEmpty && batchItems.allSatisfy { $0.analysisState == .ready }
    }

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
                    batchItems: batchItems,
                    optionsStore: exportOptionsStore,
                    isExporting: isExporting,
                    exportProgress: exportProgress,
                    exportMessage: exportStatusMessage,
                    onBack: {
                        exportStatusMessage = nil
                        showExportScreen = false
                    },
                    onConfirmExport: { destinationURL in
                        if isBatchMode {
                            runBatchExport()
                        } else {
                            runExport(sourceURL: sourceURL, destinationURL: destinationURL)
                        }
                    }
                )
            } else {
                editorScreen
            }
        }
        .sheet(isPresented: $showExportCompletedSheet) {
            VStack(spacing: 20) {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(.green)
                    Text("Export Completed")
                        .font(.title2.weight(.semibold))
                }

                HStack(spacing: 12) {
                    Button("Select more files") {
                        showExportCompletedSheet = false
                        showExportScreen = false
                        exportStatusMessage = nil
                        audioEngine?.stop()
                        videoPlayer?.pause()
                        videoPlayer = nil
                        batchItems.removeAll()
                        selectedItemID = nil
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Quit") {
                        showExportCompletedSheet = false
                        DispatchQueue.main.async {
                            NSApp.terminate(nil)
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(28)
            .frame(minWidth: 320)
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
                        macroControlDeck(chain: chainState)
                        signalChainStrip(chain: chainState)
                    }
                    .padding(18)
                }
            } else {
                emptyDropZone
            }

            if isBatchMode && !showExportScreen {
                Divider()
                BatchFilmstripView(
                    items: batchItems,
                    selectedID: selectedItem?.id,
                    onSelect: { selectItem($0) },
                    onRemove: { removeItem($0) }
                )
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

            Button("Open File...") {
                openFileDialog()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func telemetryBadge(label: String, value: String) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 10, weight: .bold))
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
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                Text("/")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text(formatTime(analysis.durationSeconds))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)

                Spacer()

                HStack(spacing: 8) {
                    telemetryBadge(label: "RMS", value: String(format: "%.1f dB", analysis.integratedRMSDB))
                    telemetryBadge(label: "LUFS", value: String(format: "%.1f", analysis.integratedLUFS))
                    telemetryBadge(label: "PEAK", value: String(format: "%.1f dB", analysis.samplePeakDB))
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Signal Chain Strip

    private func signalChainStrip(chain: SignalChainState) -> some View {
        @Bindable var chain = chain
        return HStack(spacing: 10) {
            moduleCard(
                id: .denoiser,
                selectedPreset: $chain.selectedDenoiserPreset,
                presetNames: presetStore.denoiserPresets.map(\.name)
            ) { presetName in
                if let p = presetStore.denoiserPresets.first(where: { $0.name == presetName }) {
                    var updated = p.parameters
                    updated.isBypassed = chain.denoiser.isBypassed
                    chain.denoiser = updated
                    audioEngine?.syncParameters()
                }
            }

            Image(systemName: "arrow.right")
                .foregroundStyle(.secondary)

            moduleCard(
                id: .parametricEQ,
                selectedPreset: $chain.selectedEQPreset,
                presetNames: presetStore.eqPresets.map(\.name)
            ) { presetName in
                if let p = presetStore.eqPresets.first(where: { $0.name == presetName }) {
                    var updated = p.parameters
                    updated.isBypassed = chain.parametricEQ.isBypassed
                    chain.parametricEQ = updated
                    audioEngine?.syncParameters()
                }
            }

            Image(systemName: "arrow.right")
                .foregroundStyle(.secondary)

            moduleCard(
                id: .compressorStage1,
                selectedPreset: $chain.selectedComp1Preset,
                presetNames: presetStore.comp1Presets.map(\.name)
            ) { presetName in
                if let p = presetStore.comp1Presets.first(where: { $0.name == presetName }) {
                    var updated = p.parameters
                    updated.isBypassed = chain.compressorStage1.isBypassed
                    chain.compressorStage1 = updated
                    audioEngine?.syncParameters()
                }
            }

            Image(systemName: "arrow.right")
                .foregroundStyle(.secondary)

            moduleCard(
                id: .finalLimiter,
                selectedPreset: $chain.selectedFinalPreset,
                presetNames: presetStore.finalLimiterPresets.map(\.name)
            ) { presetName in
                if let p = presetStore.finalLimiterPresets.first(where: { $0.name == presetName }) {
                    var updated = p.parameters
                    updated.inputGainDB = chain.finalLimiter.inputGainDB
                    updated.isBypassed = chain.finalLimiter.isBypassed
                    chain.finalLimiter = updated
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
        let displayName = moduleDisplayName(for: id)
        return VStack(spacing: 10) {
            // Top-left power button
            HStack {
                Button {
                    toggleModuleBypass(id)
                } label: {
                    Image(systemName: "power")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isModuleBypassed(id) ? Color.secondary : Color.orange)
                }
                .buttonStyle(.plain)
                .help(isModuleBypassed(id) ? "Enable \(displayName)" : "Bypass \(displayName)")

                Spacer()
            }

            Spacer(minLength: 0)

            // Centered Module Icon
            Image(systemName: moduleIconName(for: id))
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(isModuleBypassed(id) ? Color.secondary : Color.primary)

            // Centered Title
            Text(displayName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)

            // Centered Preset Dropdown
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
            .frame(maxWidth: 130)

            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 140)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture {
            selectedCustomModule = id
        }
    }

    private func moduleDisplayName(for id: ChainModuleID) -> String {
        switch id {
        case .denoiser: return "De-Noise"
        case .parametricEQ: return "Equalizer"
        case .compressorStage1: return "Compressor"
        case .finalLimiter: return "Output Boost"
        case .intakeLimiter: return id.shortName
        }
    }

    private func moduleIconName(for id: ChainModuleID) -> String {
        switch id {
        case .denoiser: return "waveform"
        case .parametricEQ: return "slider.vertical.3"
        case .compressorStage1: return "dial.medium"
        case .finalLimiter: return "speaker.wave.3"
        case .intakeLimiter: return "shield"
        }
    }

    private func isModuleBypassed(_ id: ChainModuleID) -> Bool {
        switch id {
        case .denoiser: return chainState.denoiser.isBypassed
        case .intakeLimiter: return chainState.intakeLimiter.isBypassed
        case .parametricEQ: return chainState.parametricEQ.isBypassed
        case .compressorStage1: return chainState.compressorStage1.isBypassed
        case .finalLimiter: return chainState.finalLimiter.isBypassed
        }
    }

    private func toggleModuleBypass(_ id: ChainModuleID) {
        switch id {
        case .denoiser: chainState.denoiser.isBypassed.toggle()
        case .intakeLimiter: chainState.intakeLimiter.isBypassed.toggle()
        case .parametricEQ: chainState.parametricEQ.isBypassed.toggle()
        case .compressorStage1: chainState.compressorStage1.isBypassed.toggle()
        case .finalLimiter: chainState.finalLimiter.isBypassed.toggle()
        }
        audioEngine?.syncParameters()
    }

    // MARK: - 5 Macro Controls

    private func macroControlDeck(chain: SignalChainState) -> some View {
        @Bindable var chain = chain
        return HStack(spacing: 14) {
            MacroKnobView(
                title: "Denoiser",
                subtitle: "",
                value: Binding(
                    get: { chain.denoiser.wetDryMix },
                    set: {
                        chain.denoiser.wetDryMix = $0
                        chain.selectedDenoiserPreset = PresetStore.customOptionName
                    }
                ),
                accentColor: .blue
            ) {
                audioEngine?.syncParameters()
            }

            MacroKnobView(
                title: "Low Cut Freq",
                subtitle: "",
                value: Binding(
                    get: {
                        let hz = chain.parametricEQ.bands.first(where: { $0.filterType == .highPass })?.frequencyHz ?? 80.0
                        return max(0.0, min(1.0, hz / 800.0))
                    },
                    set: {
                        if let idx = chain.parametricEQ.bands.firstIndex(where: { $0.filterType == .highPass }) {
                            chain.parametricEQ.bands[idx].frequencyHz = $0 * 800.0
                            chain.selectedEQPreset = PresetStore.customOptionName
                        }
                    }
                ),
                accentColor: .orange
            ) {
                audioEngine?.syncParameters()
            }

            MacroKnobView(
                title: "Vocal Boost",
                subtitle: "",
                value: $chain.vocalBoost,
                accentColor: .cyan
            ) {
                chain.selectedEQPreset = PresetStore.customOptionName
                audioEngine?.syncParameters()
            }

            MacroKnobView(
                title: "Volume Boost",
                subtitle: "",
                value: Binding(
                    get: { max(0.0, min(1.0, chain.finalLimiter.inputGainDB / 24.0)) },
                    set: {
                        chain.finalLimiter.inputGainDB = $0 * 24.0
                        chain.selectedFinalPreset = PresetStore.customOptionName
                    }
                ),
                accentColor: .green
            ) {
                audioEngine?.syncParameters()
            }

            MacroKnobView(
                title: "Global Wet/Dry",
                subtitle: "Click to Toggle",
                value: $chain.wetDryMix,
                accentColor: .purple,
                onTap: {
                    chain.wetDryMix = chain.wetDryMix > 0.5 ? 0.0 : 1.0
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
            Text(footerStatusText)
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
            .disabled(sourceURL == nil || analysis == nil || (isBatchMode && !allItemsAnalyzed))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var footerStatusText: String {
        if batchItems.isEmpty || analysis == nil {
            return "Open or drop a media file to begin"
        }
        if isBatchMode {
            let readyCount = batchItems.filter { $0.analysisState == .ready }.count
            if readyCount < batchItems.count {
                return "Analyzing \(readyCount) of \(batchItems.count) files..."
            }
            return "\(batchItems.count) files ready to export"
        }
        return "Ready to export"
    }

    // MARK: - Actions

    private func openFileDialog() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .audio, .wav, .mp3, .mpeg4Audio, .aiff]
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            enqueueFiles(urls: panel.urls)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        Task { @MainActor in
            var urls: [URL] = []
            for provider in fileProviders {
                let url: URL? = await withCheckedContinuation { continuation in
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        guard let data = item as? Data,
                              let url = URL(dataRepresentation: data, relativeTo: nil) else {
                            continuation.resume(returning: nil)
                            return
                        }
                        continuation.resume(returning: url)
                    }
                }
                if let url {
                    urls.append(url)
                }
            }
            if !urls.isEmpty {
                enqueueFiles(urls: urls)
            }
        }
        return true
    }

    private func enqueueFiles(urls: [URL]) {
        let existingStandardized = Set(batchItems.map { $0.url.standardizedFileURL })
        var newItems: [BatchItem] = []

        for url in urls {
            let std = url.standardizedFileURL
            if !existingStandardized.contains(std) && !newItems.contains(where: { $0.url.standardizedFileURL == std }) {
                newItems.append(BatchItem(url: url, persistsChanges: false))
            }
        }

        if newItems.isEmpty {
            // If user dropped a duplicate of an existing file, select it if single drop
            if urls.count == 1, let firstURL = urls.first,
               let match = batchItems.first(where: { $0.url.standardizedFileURL == firstURL.standardizedFileURL }) {
                selectItem(match)
            }
            return
        }

        let wasEmpty = batchItems.isEmpty
        batchItems.append(contentsOf: newItems)

        // Single-file mode persists changes; batch mode does not overwrite saved defaults
        let shouldPersist = batchItems.count <= 1
        for item in batchItems {
            item.chainState.persistsChanges = shouldPersist
        }

        errorMessage = nil
        if wasEmpty, let first = newItems.first {
            selectedItemID = first.id
            isAnalyzing = true
        }

        analyzePendingItems(newItems)
    }

    private func analyzePendingItems(_ items: [BatchItem]) {
        Task { @MainActor in
            let maxConcurrent = 2
            var index = 0

            await withTaskGroup(of: Void.self) { group in
                while index < items.count && index < maxConcurrent {
                    let item = items[index]
                    index += 1
                    group.addTask { @MainActor in
                        await self.analyzeItem(item)
                    }
                }

                while await group.next() != nil {
                    if index < items.count {
                        let item = items[index]
                        index += 1
                        group.addTask { @MainActor in
                            await self.analyzeItem(item)
                        }
                    }
                }
            }
            isAnalyzing = false
        }
    }

    private func analyzeItem(_ item: BatchItem) async {
        item.analysisState = .analyzing
        async let thumbTask = ThumbnailGenerator.generate(for: item.url)

        do {
            let result = try await AudioAnalyzer.analyze(url: item.url)
            let thumb = await thumbTask
            item.thumbnail = thumb
            item.chainState.configureFromAnalysis(result)
            item.analysis = result
            item.analysisState = .ready

            if selectedItem?.id == item.id {
                try await loadActiveItemIntoPlayers(item)
            }
        } catch {
            let thumb = await thumbTask
            item.thumbnail = thumb
            item.analysisState = .failed(error.localizedDescription)
            if selectedItem?.id == item.id {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func selectItem(_ item: BatchItem) {
        guard selectedItemID != item.id else { return }
        audioEngine?.stop()
        videoPlayer?.pause()
        videoPlayer = nil
        selectedItemID = item.id
        errorMessage = nil

        if item.analysisState == .ready {
            Task { @MainActor in
                try? await loadActiveItemIntoPlayers(item)
            }
        } else if case .failed(let msg) = item.analysisState {
            errorMessage = msg
        }
    }

    private func removeItem(_ item: BatchItem) {
        let wasSelected = (selectedItem?.id == item.id)
        batchItems.removeAll { $0.id == item.id }

        let shouldPersist = batchItems.count <= 1
        for remaining in batchItems {
            remaining.chainState.persistsChanges = shouldPersist
        }

        if batchItems.isEmpty {
            audioEngine?.stop()
            videoPlayer?.pause()
            videoPlayer = nil
            selectedItemID = nil
            errorMessage = nil
        } else if wasSelected, let nextItem = batchItems.first {
            selectedItemID = nextItem.id
            if nextItem.analysisState == .ready {
                Task { @MainActor in
                    try? await loadActiveItemIntoPlayers(nextItem)
                }
            }
        }
    }

    private func loadActiveItemIntoPlayers(_ item: BatchItem) async throws {
        guard let result = item.analysis else { return }
        exportOptionsStore.configureForInput(hasVideoTrack: result.hasVideoTrack)

        if audioEngine == nil {
            audioEngine = AudioChainEngine(state: item.chainState)
        } else {
            audioEngine?.setState(item.chainState)
        }
        try await audioEngine?.load(url: item.url)

        if result.hasVideoTrack {
            let player = AVPlayer(url: item.url)
            player.isMuted = true
            videoPlayer = player
        } else {
            videoPlayer = nil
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
                showExportCompletedSheet = true
            } catch {
                exportStatusMessage = "Error: \(error.localizedDescription)"
            }
            isExporting = false
        }
    }

    private func runBatchExport() {
        guard let audioEngine else { return }
        isExporting = true
        exportProgress = 0.0
        exportStatusMessage = "Exporting 1 of \(batchItems.count)..."
        let baseSettings = exportOptionsStore.currentSettings
        let saveFolder = exportOptionsStore.selectedSaveFolderPath

        for item in batchItems {
            item.exportState = .pending
        }

        Task { @MainActor in
            var completedCount = 0
            var failedCount = 0

            for (idx, item) in batchItems.enumerated() {
                exportStatusMessage = "Exporting \(idx + 1) of \(batchItems.count): \(item.filename)"
                item.exportState = .exporting(0.0)
                audioEngine.setState(item.chainState)

                var itemSettings = baseSettings
                if item.analysis?.hasVideoTrack == false {
                    itemSettings.audioOnly = true
                }

                do {
                    let outputURL = try await VideoExporter.export(
                        sourceURL: item.url,
                        destinationURL: nil,
                        saveFolderPath: saveFolder,
                        settings: itemSettings,
                        engine: audioEngine,
                        onProgress: { progress in
                            Task { @MainActor in
                                item.exportState = .exporting(progress)
                                exportProgress = (Double(idx) + progress) / Double(max(1, batchItems.count))
                            }
                        }
                    )
                    item.exportState = .completed(outputURL)
                    completedCount += 1
                } catch {
                    item.exportState = .failed(error.localizedDescription)
                    failedCount += 1
                }
            }

            if let current = selectedItem {
                audioEngine.setState(current.chainState)
            }

            if failedCount == 0 {
                exportStatusMessage = "Exported \(completedCount) files"
                showExportCompletedSheet = true
            } else {
                exportStatusMessage = "Error: \(failedCount) of \(batchItems.count) exports failed"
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
