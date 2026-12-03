import SwiftUI

struct BatchFilmstripView: View {
    let items: [BatchItem]
    let selectedID: UUID?
    let onSelect: (BatchItem) -> Void
    let onRemove: (BatchItem) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(items) { item in
                        BatchThumbnailCard(
                            item: item,
                            isSelected: item.id == selectedID,
                            onSelect: { onSelect(item) },
                            onRemove: { onRemove(item) }
                        )
                        .id(item.id)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
            }
            .background(Color.white.opacity(0.03))
            .onChange(of: selectedID) { _, newID in
                if let newID {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(newID, anchor: .center)
                    }
                }
            }
        }
    }
}

private struct BatchThumbnailCard: View {
    let item: BatchItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topTrailing) {
                // Thumbnail or audio placeholder
                Group {
                    if let thumbnail = item.thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        ZStack {
                            Color.white.opacity(0.07)
                            Image(systemName: item.analysis?.hasVideoTrack == false ? "waveform" : "film")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: 112, height: 63)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(
                            isSelected ? Color.accentColor : Color.white.opacity(0.12),
                            lineWidth: isSelected ? 2 : 1
                        )
                )
                .overlay {
                    if item.analysisState == .pending || item.analysisState == .analyzing {
                        ZStack {
                            Color.black.opacity(0.45)
                            ProgressView()
                                .controlSize(.small)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else if case .failed = item.analysisState {
                        ZStack {
                            Color.black.opacity(0.55)
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }

                if isHovered {
                    Button {
                        onRemove()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.white, Color.black.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                    .padding(4)
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(item.filename)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(formattedDuration)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 112, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect()
        }
        .onHover { hovering in
            isHovered = hovering
        }
        .help(item.filename)
    }

    private var formattedDuration: String {
        guard let seconds = item.analysis?.durationSeconds else {
            return "--:--"
        }
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
