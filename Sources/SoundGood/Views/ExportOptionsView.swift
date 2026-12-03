import AppKit
import SoundGoodCore
import SwiftUI

struct ExportOptionsView: View {
    let sourceURL: URL
    let analysis: AudioAnalysisResult?
    @Bindable var optionsStore: ExportOptionsStore
    let isExporting: Bool
    let exportProgress: Double
    let exportMessage: String?
    let onBack: () -> Void
    let onConfirmExport: (URL?) -> Void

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
                    Image(systemName: optionsStore.isCurrentInputAudioOnly ? "waveform" : "film")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 4) {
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
                    .disabled(optionsStore.isCurrentInputAudioOnly || isExporting)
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
                if !optionsStore.currentSettings.audioOnly && !optionsStore.isCurrentInputAudioOnly {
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
                            ForEach(VideoSizeReduction.allCases) { option in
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
