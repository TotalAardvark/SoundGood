import AppKit
import AVFoundation
import Foundation
import Observation
import SoundGoodCore

enum BatchAnalysisState: Equatable {
    case pending
    case analyzing
    case ready
    case failed(String)
}

enum BatchExportState: Equatable {
    case pending
    case exporting(Double)
    case completed(URL)
    case failed(String)
}

@MainActor
@Observable
final class BatchItem: Identifiable {
    let id = UUID()
    let url: URL
    var thumbnail: NSImage?
    var analysis: AudioAnalysisResult?
    var chainState: SignalChainState
    var analysisState: BatchAnalysisState = .pending
    var exportState: BatchExportState = .pending

    var filename: String { url.lastPathComponent }

    init(url: URL, persistsChanges: Bool = false) {
        self.url = url
        self.chainState = SignalChainState(persistsChanges: persistsChanges)
    }
}

enum ThumbnailGenerator {
    static func generate(for url: URL) async -> NSImage? {
        let asset = AVURLAsset(url: url)
        let tracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
        guard !tracks.isEmpty else { return nil }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 136)

        let duration = (try? await asset.load(.duration)) ?? .zero
        let targetSeconds = max(0.0, min(duration.seconds * 0.1, 3.0))
        let time = CMTime(seconds: targetSeconds, preferredTimescale: 600)

        return await withCheckedContinuation { continuation in
            generator.generateCGImageAsynchronously(for: time) { cgImage, _, _ in
                if let cgImage {
                    let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                    continuation.resume(returning: nsImage)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
