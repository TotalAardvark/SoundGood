import AVFoundation
import Foundation
import Observation

public struct VideoCompressionPlan: Equatable, Sendable {
    /// Target dimensions in the track's unrotated natural coordinate space (even integers >= 2).
    public let naturalWidth: Int
    public let naturalHeight: Int
    /// Target dimensions in display orientation (accounting for `preferredTransform`).
    public let displayWidth: Int
    public let displayHeight: Int
    /// Target average H.264 bitrate in bps, or `nil` when video should pass through without re-encoding.
    public let targetBitrateBps: Int?

    public var isPassthrough: Bool { targetBitrateBps == nil }
}

public enum VideoSizeReduction: String, CaseIterable, Codable, Sendable, Identifiable {
    case off = "Off (Passthrough)"
    case low = "Low"
    case lower = "Lower"
    case lowest = "Lowest"

    public var id: String { rawValue }

    public var shortDescription: String {
        switch self {
        case .off:
            return "Keeps original video untouched with zero re-encoding while saving enhanced audio."
        case .low:
            return "Keeps original resolution with a noticeable size drop and crisp sharpness."
        case .lower:
            return "Scales down to 1080p max with clean quality for easy sharing."
        case .lowest:
            return "Scales down to 720p max for the smallest practical messaging-ready file."
        }
    }

    /// Computes resolution-aware target dimensions and bitrate for a video track.
    public func compressionPlan(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform = .identity,
        inputBitrateBps: Double,
        frameRate: Double = 30.0
    ) -> VideoCompressionPlan {
        let rawNaturalW = abs(Double(naturalSize.width))
        let rawNaturalH = abs(Double(naturalSize.height))
        let transformed = naturalSize.applying(preferredTransform)
        let rawDisplayW = abs(Double(transformed.width))
        let rawDisplayH = abs(Double(transformed.height))

        let fallbackNaturalW = rawNaturalW > 0 ? rawNaturalW : 1920.0
        let fallbackNaturalH = rawNaturalH > 0 ? rawNaturalH : 1080.0
        let displayW = rawDisplayW > 0 ? rawDisplayW : fallbackNaturalW
        let displayH = rawDisplayH > 0 ? rawDisplayH : fallbackNaturalH

        let origNaturalW = Self.makeEven(Int(fallbackNaturalW.rounded()))
        let origNaturalH = Self.makeEven(Int(fallbackNaturalH.rounded()))
        let origDisplayW = Self.makeEven(Int(displayW.rounded()))
        let origDisplayH = Self.makeEven(Int(displayH.rounded()))

        if self == .off {
            return VideoCompressionPlan(
                naturalWidth: origNaturalW,
                naturalHeight: origNaturalH,
                displayWidth: origDisplayW,
                displayHeight: origDisplayH,
                targetBitrateBps: nil
            )
        }

        // Never upscale; cap bounding box based on display orientation.
        let scale: Double
        switch self {
        case .off, .low:
            scale = 1.0
        case .lower:
            scale = Self.fitScale(displayWidth: displayW, displayHeight: displayH, capLong: 1920.0, capShort: 1080.0)
        case .lowest:
            scale = Self.fitScale(displayWidth: displayW, displayHeight: displayH, capLong: 1280.0, capShort: 720.0)
        }

        let targetNaturalW = scale < 1.0 ? Self.makeEven(Int((fallbackNaturalW * scale).rounded())) : origNaturalW
        let targetNaturalH = scale < 1.0 ? Self.makeEven(Int((fallbackNaturalH * scale).rounded())) : origNaturalH
        let targetDisplayW = scale < 1.0 ? Self.makeEven(Int((displayW * scale).rounded())) : origDisplayW
        let targetDisplayH = scale < 1.0 ? Self.makeEven(Int((displayH * scale).rounded())) : origDisplayH

        let effectiveFps = (frameRate.isFinite && frameRate > 0) ? min(120.0, max(12.0, frameRate)) : 30.0
        let fpsFactor = sqrt(effectiveFps / 30.0)
        let targetPixels = Double(targetDisplayW * targetDisplayH)
        let hasKnownSourceBitrate = inputBitrateBps.isFinite && inputBitrateBps > 0
        let sourceBps = hasKnownSourceBitrate ? inputBitrateBps : 6_000_000.0

        // 1. Lowest: 720p baseline (~2.2-2.4 Mbps at 720p30, scaled down if resolution < 720p)
        let lowestPixelCap = 1280.0 * 720.0
        let lowestPixels = min(targetPixels, lowestPixelCap)
        let lowestBaseline = 2_300_000.0 * fpsFactor * (lowestPixels / lowestPixelCap)
        let lowestFloor = targetPixels * 30.0 * fpsFactor * 0.030
        let lowestCap = scale >= 1.0 ? min(sourceBps * 0.60, lowestBaseline) : lowestBaseline
        let lowestDesired = max(lowestFloor, lowestCap)

        // 2. Lower: 1080p baseline (~4.0 Mbps at 1080p30), strictly >= 1.35x lowestDesired
        let lowerPixelCap = 1920.0 * 1080.0
        let lowerPixels = min(targetPixels, lowerPixelCap)
        let lowerBaseline = 4_000_000.0 * fpsFactor * (lowerPixels / lowerPixelCap)
        let lowerFloor = targetPixels * 30.0 * fpsFactor * 0.038
        let lowerDesired = max(lowerFloor, lowerBaseline, lowestDesired * 1.35)

        // 3. Low: native resolution, strictly >= 1.25x lowerDesired
        let lowFloor = targetPixels * 30.0 * fpsFactor * 0.045
        let lowDesired = max(lowFloor, sourceBps * 0.42, lowerDesired * 1.25)

        let desiredBps: Double
        switch self {
        case .off:
            desiredBps = sourceBps
        case .low:
            desiredBps = lowDesired
        case .lower:
            desiredBps = lowerDesired
        case .lowest:
            desiredBps = lowestDesired
        }

        // Source-bitrate guard: avoid inflating bitrate above the source.
        let guardedBps = min(sourceBps, desiredBps)
        let finalBps = max(120_000, Int(guardedBps.rounded()))

        // Skip unnecessary video re-encode if resolution is unchanged and source is already lean.
        if scale >= 1.0, hasKnownSourceBitrate, Double(finalBps) >= sourceBps * 0.98 {
            return VideoCompressionPlan(
                naturalWidth: origNaturalW,
                naturalHeight: origNaturalH,
                displayWidth: origDisplayW,
                displayHeight: origDisplayH,
                targetBitrateBps: nil
            )
        }

        return VideoCompressionPlan(
            naturalWidth: targetNaturalW,
            naturalHeight: targetNaturalH,
            displayWidth: targetDisplayW,
            displayHeight: targetDisplayH,
            targetBitrateBps: finalBps
        )
    }

    public func estimatedOutputSizeText(
        durationSeconds: Double,
        inputFileSizeBytes: Int64,
        inputVideoBitrateBps: Double,
        videoWidth: Double = 0,
        videoHeight: Double = 0,
        videoFrameRate: Double = 30.0
    ) -> String {
        let plan = compressionPlan(
            naturalSize: CGSize(
                width: videoWidth > 0 ? videoWidth : 1920.0,
                height: videoHeight > 0 ? videoHeight : 1080.0
            ),
            preferredTransform: .identity,
            inputBitrateBps: inputVideoBitrateBps,
            frameRate: videoFrameRate
        )
        let bytes: Double
        if let targetBps = plan.targetBitrateBps {
            let audioBps = 256_000.0
            let rawBytes = max(0, durationSeconds) * (Double(targetBps) + audioBps) / 8.0
            bytes = inputFileSizeBytes > 0 ? min(Double(inputFileSizeBytes), rawBytes) : rawBytes
        } else {
            bytes = Double(max(0, inputFileSizeBytes))
        }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private static func fitScale(displayWidth: Double, displayHeight: Double, capLong: Double, capShort: Double) -> Double {
        let isPortrait = displayHeight > displayWidth
        let maxW = isPortrait ? capShort : capLong
        let maxH = isPortrait ? capLong : capShort
        return min(1.0, maxW / displayWidth, maxH / displayHeight)
    }

    private static func makeEven(_ value: Int) -> Int {
        max(2, (value / 2) * 2)
    }
}

public struct ExportSettings: Equatable, Codable, Sendable {
    public var audioOnly: Bool
    public var overwriteOriginal: Bool
    public var sizeReduction: VideoSizeReduction

    public init(
        audioOnly: Bool = false,
        overwriteOriginal: Bool = false,
        sizeReduction: VideoSizeReduction = .off
    ) {
        self.audioOnly = audioOnly
        self.overwriteOriginal = overwriteOriginal
        self.sizeReduction = sizeReduction
    }
}

@MainActor
@Observable
public final class ExportOptionsStore {
    /// Sticky settings for video files (preserved even when an audio-only file temporarily flips export to audio-only).
    public var savedVideoSettings: ExportSettings

    /// Active settings shown on the Export screen for the current file.
    public var currentSettings: ExportSettings
    public var isCurrentInputAudioOnly: Bool = false

    /// `nil` means "Same Folder" as source file.
    public var selectedSaveFolderPath: String? {
        didSet { persistLocations() }
    }
    public var recentSaveFolders: [String] = [] {
        didSet { persistLocations() }
    }

    private let defaults: UserDefaults
    private let selectedFolderKey = "SoundGood.SelectedSaveFolder"
    private let recentFoldersKey = "SoundGood.RecentSaveFolders"

    public init(initial: ExportSettings = ExportSettings(), defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.savedVideoSettings = initial
        self.currentSettings = initial
        self.selectedSaveFolderPath = defaults.string(forKey: selectedFolderKey)
        self.recentSaveFolders = defaults.stringArray(forKey: recentFoldersKey) ?? []
    }

    public func addRecentFolder(_ path: String) {
        var updated = recentSaveFolders.filter { $0 != path }
        updated.insert(path, at: 0)
        if updated.count > 5 {
            updated = Array(updated.prefix(5))
        }
        recentSaveFolders = updated
        selectedSaveFolderPath = path
    }

    private func persistLocations() {
        defaults.set(selectedSaveFolderPath, forKey: selectedFolderKey)
        defaults.set(recentSaveFolders, forKey: recentFoldersKey)
    }

    public func configureForInput(hasVideoTrack: Bool) {
        isCurrentInputAudioOnly = !hasVideoTrack
        if hasVideoTrack {
            currentSettings = savedVideoSettings
        } else {
            // Auto-flip to audio-only without mutating savedVideoSettings
            var audioSettings = savedVideoSettings
            audioSettings.audioOnly = true
            currentSettings = audioSettings
        }
    }

    public func commitUsedSettings() {
        if !isCurrentInputAudioOnly {
            savedVideoSettings = currentSettings
        } else {
            // Preserve savedVideoSettings.audioOnly for future video files, but remember overwriteOriginal
            savedVideoSettings.overwriteOriginal = currentSettings.overwriteOriginal
        }
    }
}

public enum VideoExporterError: Error, LocalizedError {
    case exportFailed(String)
    case missingOutputURL

    public var errorDescription: String? {
        switch self {
        case .exportFailed(let msg): return "Export failed: \(msg)"
        case .missingOutputURL: return "Could not determine output file location."
        }
    }
}

public enum VideoExporter {
    public static func defaultOutputURL(for sourceURL: URL, settings: ExportSettings, saveFolderPath: String? = nil) -> URL {
        let dir: URL
        if let saveFolderPath, !settings.overwriteOriginal {
            dir = URL(fileURLWithPath: saveFolderPath, isDirectory: true)
        } else {
            dir = sourceURL.deletingLastPathComponent()
        }
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let ext: String
        if settings.audioOnly {
            ext = "m4a"
        } else {
            let srcExt = sourceURL.pathExtension.lowercased()
            ext = (srcExt == "mov" || srcExt == "mp4" || srcExt == "m4v") ? srcExt : "mp4"
        }

        if settings.overwriteOriginal {
            return dir.appendingPathComponent("\(baseName).\(ext)")
        } else {
            let suffix: String
            if settings.audioOnly {
                suffix = " cleaned"
            } else {
                switch settings.sizeReduction {
                case .off: suffix = " cleaned"
                case .low: suffix = " (low)"
                case .lower: suffix = " (lower)"
                case .lowest: suffix = " (lowest)"
                }
            }
            return uniqueURL(in: dir, baseName: "\(baseName)\(suffix)", ext: ext)
        }
    }

    private static func uniqueURL(in dir: URL, baseName: String, ext: String) -> URL {
        var candidate = dir.appendingPathComponent("\(baseName).\(ext)")
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(baseName)_\(index).\(ext)")
            index += 1
        }
        return candidate
    }

    /// Exports processed audio (and passthrough or re-encoded video) to the destination URL.
    @MainActor
    public static func export(
        sourceURL: URL,
        destinationURL: URL?,
        saveFolderPath: String? = nil,
        settings: ExportSettings,
        engine: AudioChainEngine,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> URL {
        let finalURL = destinationURL ?? defaultOutputURL(for: sourceURL, settings: settings, saveFolderPath: saveFolderPath)

        onProgress?(0.10)
        // 1. Render processed audio offline through the exact AU signal chain
        let processedPCM = try await engine.renderOffline(sourceURL: sourceURL)
        onProgress?(0.40)

        // Write processed PCM to a temporary .caf file so AVAssetReader can feed AVAssetWriter cleanly
        let tempDir = FileManager.default.temporaryDirectory
        let tempAudioURL = tempDir.appendingPathComponent(UUID().uuidString).appendingPathExtension("caf")
        defer { try? FileManager.default.removeItem(at: tempAudioURL) }

        do {
            let outFile = try AVAudioFile(forWriting: tempAudioURL, settings: processedPCM.format.settings)
            try outFile.write(from: processedPCM)
        } catch {
            throw VideoExporterError.exportFailed("Could not write temporary audio: \(error.localizedDescription)")
        }

        // Write final output to a staging temp URL first (safe for overwriteOriginal)
        let stagingExt = finalURL.pathExtension.isEmpty ? (settings.audioOnly ? "m4a" : "mp4") : finalURL.pathExtension
        let stagingURL = tempDir.appendingPathComponent(UUID().uuidString).appendingPathExtension(stagingExt)
        defer { try? FileManager.default.removeItem(at: stagingURL) }

        if settings.audioOnly {
            try await muxAudioOnly(tempAudioURL: tempAudioURL, stagingURL: stagingURL, sampleRate: processedPCM.format.sampleRate, channels: Int(processedPCM.format.channelCount))
        } else {
            try await muxVideoAndAudio(
                sourceVideoURL: sourceURL,
                tempAudioURL: tempAudioURL,
                stagingURL: stagingURL,
                sizeReduction: settings.sizeReduction,
                sampleRate: processedPCM.format.sampleRate,
                channels: Int(processedPCM.format.channelCount)
            )
        }
        onProgress?(0.92)

        // Move staging file to final destination
        let fm = FileManager.default
        if settings.overwriteOriginal && fm.fileExists(atPath: finalURL.path) {
            _ = try fm.replaceItemAt(finalURL, withItemAt: stagingURL)
        } else {
            if fm.fileExists(atPath: finalURL.path) {
                try fm.removeItem(at: finalURL)
            }
            try fm.moveItem(at: stagingURL, to: finalURL)
        }

        onProgress?(1.0)
        return finalURL
    }

    private static func muxAudioOnly(
        tempAudioURL: URL,
        stagingURL: URL,
        sampleRate: Double,
        channels: Int
    ) async throws {
        let audioAsset = AVURLAsset(url: tempAudioURL)
        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        guard let audioTrack = audioTracks.first else {
            throw VideoExporterError.exportFailed("Missing rendered audio track.")
        }

        let reader = try AVAssetReader(asset: audioAsset)
        let readerOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(readerOutput)

        let writer = try AVAssetWriter(outputURL: stagingURL, fileType: .m4a)
        let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_Variable,
            AVEncoderAudioQualityForVBRKey: AVAudioQuality.high.rawValue
        ])
        writer.add(writerInput)

        guard reader.startReading(), writer.startWriting() else {
            throw VideoExporterError.exportFailed(writer.error?.localizedDescription ?? reader.error?.localizedDescription ?? "Failed to start audio export.")
        }
        writer.startSession(atSourceTime: .zero)

        try await pumpSamples(from: readerOutput, to: writerInput)
        writerInput.markAsFinished()
        await writer.finishWriting()
        if writer.status == .failed {
            throw VideoExporterError.exportFailed(writer.error?.localizedDescription ?? "Audio export failed.")
        }
    }

    private static func muxVideoAndAudio(
        sourceVideoURL: URL,
        tempAudioURL: URL,
        stagingURL: URL,
        sizeReduction: VideoSizeReduction,
        sampleRate: Double,
        channels: Int
    ) async throws {
        let videoAsset = AVURLAsset(url: sourceVideoURL)
        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            // Fallback to audio-only if video track is missing
            try await muxAudioOnly(tempAudioURL: tempAudioURL, stagingURL: stagingURL, sampleRate: sampleRate, channels: channels)
            return
        }

        let audioAsset = AVURLAsset(url: tempAudioURL)
        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        guard let audioTrack = audioTracks.first else {
            throw VideoExporterError.exportFailed("Missing rendered audio track.")
        }

        let fileType: AVFileType = stagingURL.pathExtension.lowercased() == "mov" ? .mov : .mp4
        let writer = try AVAssetWriter(outputURL: stagingURL, fileType: fileType)

        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let inputBitrate = Double(try await videoTrack.load(.estimatedDataRate))
        let nominalFrameRate = Double(try await videoTrack.load(.nominalFrameRate))
        let plan = sizeReduction.compressionPlan(
            naturalSize: naturalSize,
            preferredTransform: preferredTransform,
            inputBitrateBps: inputBitrate,
            frameRate: nominalFrameRate
        )

        print("[VideoExporter] Tier=\(sizeReduction.rawValue) source=\(Int(abs(naturalSize.width)))x\(Int(abs(naturalSize.height)))@\(String(format: "%.2f", nominalFrameRate))fps (\(Int(inputBitrate)) bps) -> targetDisplay=\(plan.displayWidth)x\(plan.displayHeight) (track=\(plan.naturalWidth)x\(plan.naturalHeight)) bitrate=\(plan.targetBitrateBps.map { "\($0) bps" } ?? "passthrough")")

        // Video Reader + Writer (Passthrough when plan.targetBitrateBps == nil)
        let videoReader = try AVAssetReader(asset: videoAsset)
        let videoReaderSettings: [String: Any]? = plan.targetBitrateBps == nil ? nil : [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: plan.naturalWidth,
            kCVPixelBufferHeightKey as String: plan.naturalHeight
        ]
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: videoReaderSettings)
        videoOutput.alwaysCopiesSampleData = false
        videoReader.add(videoOutput)

        let videoInput: AVAssetWriterInput
        if let bitrate = plan.targetBitrateBps {
            videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: plan.naturalWidth,
                AVVideoHeightKey: plan.naturalHeight,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitrate
                ]
            ])
        } else {
            // Zero re-encoding passthrough (requires sourceFormatHint)
            let formatHints = try await videoTrack.load(.formatDescriptions)
            videoInput = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: nil,
                sourceFormatHint: formatHints.first
            )
        }
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = preferredTransform
        writer.add(videoInput)

        // Audio Reader + Writer (AAC High-Quality VBR)
        let audioReader = try AVAssetReader(asset: audioAsset)
        let audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        audioReader.add(audioOutput)

        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_Variable,
            AVEncoderAudioQualityForVBRKey: AVAudioQuality.high.rawValue
        ])
        audioInput.expectsMediaDataInRealTime = false
        writer.add(audioInput)

        guard videoReader.startReading(), audioReader.startReading(), writer.startWriting() else {
            throw VideoExporterError.exportFailed(
                writer.error?.localizedDescription ??
                videoReader.error?.localizedDescription ??
                audioReader.error?.localizedDescription ??
                "Failed to start muxing."
            )
        }
        writer.startSession(atSourceTime: .zero)

        async let videoPump: Void = pumpSamples(from: videoOutput, to: videoInput)
        async let audioPump: Void = pumpSamples(from: audioOutput, to: audioInput)
        _ = try await (videoPump, audioPump)

        videoInput.markAsFinished()
        audioInput.markAsFinished()
        await writer.finishWriting()

        if writer.status == .failed {
            throw VideoExporterError.exportFailed(writer.error?.localizedDescription ?? "Muxing failed.")
        }
    }

    private static func pumpSamples(from output: AVAssetReaderTrackOutput, to input: AVAssetWriterInput) async throws {
        nonisolated(unsafe) let safeOutput = output
        nonisolated(unsafe) let safeInput = input
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let queue = DispatchQueue(label: "com.soundgood.export.\(UUID().uuidString)")
            var didFinish = false
            safeInput.requestMediaDataWhenReady(on: queue) {
                guard !didFinish else { return }
                while safeInput.isReadyForMoreMediaData {
                    if let sampleBuffer = safeOutput.copyNextSampleBuffer() {
                        if !safeInput.append(sampleBuffer) {
                            didFinish = true
                            safeInput.markAsFinished()
                            continuation.resume(throwing: VideoExporterError.exportFailed("Failed to append media sample."))
                            return
                        }
                    } else {
                        didFinish = true
                        safeInput.markAsFinished()
                        continuation.resume()
                        return
                    }
                }
            }
        }
    }
}
