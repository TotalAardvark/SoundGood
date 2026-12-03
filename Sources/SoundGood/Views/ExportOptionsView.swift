import AppKit
import SoundGoodCore
import SwiftUI

struct ExportOptionsView: View {
    let sourceURL: URL
    let analysis: AudioAnalysisResult?
    let batchItems: [BatchItem]
    @Bindable var optionsStore: ExportOptionsStore
    let isExporting: Bool
    let exportProgress: Double
    let exportMessage: String?
    let onBack: () -> Void
    let onConfirmExport: (URL?) -> Void

    private var isBatchMode: Bool { batchItems.count > 1 }
    private var batchHasVideoTrack: Bool {
        if !isBatchMode { return !optionsStore.isCurrentInputAudioOnly }
        return batchItems.contains { $0.analysis?.hasVideoTrack ?? true }
    }

    @State private var isEditingOutputName = false
    @State private var editedOutputName = ""
    @FocusState private var outputNameFocused: Bool

    private var defaultOutputURL: URL {
        VideoExporter.defaultOutputURL(
            for: sourceURL,
            settings: optionsStore.currentSettings,
            saveFolderPath: optionsStore.selectedSaveFolderPath
        )
    }

    private var displayOutputFilename: String {
        let trimmed = editedOutputName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultOutputURL.lastPathComponent : trimmed
    }

    private var resolvedDestinationURL: URL? {
        let trimmed = editedOutputName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != defaultOutputURL.lastPathComponent else {
            return nil
        }
        return defaultOutputURL.deletingLastPathComponent().appendingPathComponent(trimmed)
    }

    private var resolvedInputFileSizeBytes: Int64 {
        if let bytes = analysis?.fileSizeBytes, bytes > 0 {
            return bytes
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: sourceURL.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }

    private let sizeReductionDisplayOrder: [VideoSizeReduction] = [.off, .low, .lower, .lowest]

    var body: some View {
        VStack(spacing: 0) {
            // Header
            ZStack {
                Text("Export Options")
                    .font(.title2.bold())

                HStack {
                    Button {
                        onBack()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(isExporting)

                    Spacer()
                }
            }
            .padding()

            Divider()

            // Center Options Card
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: batchHasVideoTrack ? "film" : "waveform")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 4) {
                        if isBatchMode {
                            Text("Input: \(batchItems.count) files in batch")
                                .font(.headline)

                            Text("Output: \(batchOutputDescription)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Input: \(sourceURL.lastPathComponent)")
                                .font(.headline)

                            HStack(spacing: 4) {
                                Text("Output:")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                if isEditingOutputName {
                                    TextField("Output filename", text: $editedOutputName, onCommit: {
                                        isEditingOutputName = false
                                        outputNameFocused = false
                                    })
                                    .textFieldStyle(.roundedBorder)
                                    .font(.subheadline)
                                    .frame(maxWidth: 280)
                                    .focused($outputNameFocused)
                                    .onChange(of: outputNameFocused) { _, focused in
                                        if !focused {
                                            isEditingOutputName = false
                                        }
                                    }
                                } else {
                                    Button {
                                        if editedOutputName.isEmpty {
                                            editedOutputName = defaultOutputURL.lastPathComponent
                                        }
                                        isEditingOutputName = true
                                        outputNameFocused = true
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(displayOutputFilename)
                                                .font(.subheadline)
                                            Image(systemName: "pencil")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isExporting)
                                }
                            }
                        }
                    }
                }

                Divider()

                // Toggle 1: Video+Audio vs Audio Only
                VStack(alignment: .leading, spacing: 6) {
                    Text("Output Format")
                        .font(.subheadline.weight(.semibold))
                    Picker("Output Format", selection: $optionsStore.currentSettings.audioOnly) {
                        Text("Video + Audio").tag(false)
                        Text("Audio Only (.m4a)").tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .disabled(!batchHasVideoTrack || isExporting)
                }

                // Toggle 2: New File vs Overwrite Original
                VStack(alignment: .leading, spacing: 6) {
                    Text("Destination")
                        .font(.subheadline.weight(.semibold))
                    Picker("Destination", selection: $optionsStore.currentSettings.overwriteOriginal) {
                        Text("Export New File").tag(false)
                        Text("Overwrite Original").tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .disabled(isExporting)
                }

                // Save to: Folder + Recent 5 Locations
                if !optionsStore.currentSettings.overwriteOriginal {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Save to:")
                            .font(.subheadline.weight(.semibold))
                        Menu(displaySaveFolderName) {
                            Button("Same Folder") {
                                optionsStore.selectedSaveFolderPath = nil
                            }
                            if !optionsStore.recentSaveFolders.isEmpty {
                                Divider()
                                ForEach(optionsStore.recentSaveFolders, id: \.self) { path in
                                    Button(URL(fileURLWithPath: path).lastPathComponent) {
                                        optionsStore.selectedSaveFolderPath = path
                                    }
                                }
                            }
                            Divider()
                            Button("Select a Folder...") {
                                chooseFolder()
                            }
                        }
                        .frame(maxWidth: 260, alignment: .leading)
                        .disabled(isExporting)
                    }
                }

                // Toggle 3: Reduce Video Size with expected output size
                if !optionsStore.currentSettings.audioOnly && batchHasVideoTrack {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("Reduce Video Size")
                                .font(.subheadline.weight(.semibold))
                            Text(optionsStore.currentSettings.sizeReduction.shortDescription)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 8) {
                            ForEach(sizeReductionDisplayOrder) { option in
                                let isSelected = optionsStore.currentSettings.sizeReduction == option
                                let sizeText = option.estimatedOutputSizeText(
                                    durationSeconds: analysis?.durationSeconds ?? 0,
                                    inputFileSizeBytes: resolvedInputFileSizeBytes,
                                    inputVideoBitrateBps: analysis?.videoBitrateBps ?? 0,
                                    videoWidth: analysis?.videoWidth ?? 0,
                                    videoHeight: analysis?.videoHeight ?? 0,
                                    videoFrameRate: analysis?.videoFrameRate ?? 30.0
                                )
                                Button {
                                    optionsStore.currentSettings.sizeReduction = option
                                } label: {
                                    VStack(spacing: 2) {
                                        Text(option.rawValue)
                                            .font(.caption.weight(.semibold))
                                        Text(sizeText)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(isSelected ? .white.opacity(0.9) : .secondary)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(
                                        isSelected ? Color.accentColor : Color.white.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 8)
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(isExporting)
                            }
                        }
                    }
                }

                if isExporting || exportMessage != nil {
                    if isBatchMode {
                        VStack(alignment: .leading, spacing: 8) {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(batchItems) { item in
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack {
                                                Text(item.filename)
                                                    .font(.caption)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                                Spacer()
                                                batchItemStatusView(item)
                                            }
                                            ProgressView(value: batchItemProgress(item), total: 1.0)
                                                .progressViewStyle(.linear)
                                        }
                                    }
                                }
                                .padding(.trailing, 4)
                            }
                            .frame(maxHeight: 160)

                            if let exportMessage {
                                Text(exportMessage)
                                    .font(.callout)
                                    .foregroundStyle(exportMessage.hasPrefix("Error") ? .red : .secondary)
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            if isExporting {
                                ProgressView(value: exportProgress, total: 1.0)
                                    .progressViewStyle(.linear)
                            }
                            if let exportMessage {
                                Text(exportMessage)
                                    .font(.callout)
                                    .foregroundStyle(exportMessage.hasPrefix("Error") ? .red : .secondary)
                            }
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 600)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
            .padding(.top, 20)

            Spacer()

            Divider()

            // Shared Bottom Footer: Confirm Export sits in the EXACT same physical coordinates
            // as the Export button on MainWorkspaceView!
            HStack {
                Spacer()

                Button {
                    isEditingOutputName = false
                    outputNameFocused = false
                    onConfirmExport(resolvedDestinationURL)
                } label: {
                    Label(isExporting ? "Exporting..." : "Export", systemImage: "square.and.arrow.up")
                        .frame(width: 130, height: 28)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isExporting)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
    }

    private var displaySaveFolderName: String {
        guard let path = optionsStore.selectedSaveFolderPath else {
            return "Same Folder"
        }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    private var batchOutputDescription: String {
        if optionsStore.currentSettings.overwriteOriginal {
            return "Overwrite original filenames"
        }
        if optionsStore.currentSettings.audioOnly {
            return "<name> cleaned.m4a"
        }
        switch optionsStore.currentSettings.sizeReduction {
        case .off: return "<name> cleaned"
        case .low: return "<name> (low)"
        case .lower: return "<name> (lower)"
        case .lowest: return "<name> (lowest)"
        }
    }

    private func batchItemProgress(_ item: BatchItem) -> Double {
        switch item.exportState {
        case .pending: return 0.0
        case .exporting(let p): return p
        case .completed: return 1.0
        case .failed: return 0.0
        }
    }

    @ViewBuilder
    private func batchItemStatusView(_ item: BatchItem) -> some View {
        switch item.exportState {
        case .pending:
            Text("Waiting")
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .exporting(let p):
            Text("\(Int((p * 100).rounded()))%")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .failed(let msg):
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .help(msg)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            optionsStore.addRecentFolder(url.path)
        }
    }
}
