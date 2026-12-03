import SoundGoodCore
import SwiftUI

struct WaveformView: View {
    let bins: [WaveformBin]
    let currentTime: Double
    let duration: Double
    let intakeCeilingDB: Double
    let onSeek: (Double) -> Void

    private var progress: Double {
        guard duration > 0 else { return 0 }
        return max(0, min(1, currentTime / duration))
    }

    /// Linear amplitude for intake ceiling overlay
    private var ceilingLinear: CGFloat {
        CGFloat(pow(10.0, intakeCeilingDB / 20.0))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.black.opacity(0.32))

                if bins.isEmpty {
                    Text("Waveform will appear here")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Canvas { context, size in
                        let midY = size.height / 2.0
                        let count = bins.count
                        let step = size.width / CGFloat(max(1, count))
                        let playX = size.width * progress

                        // Waveform bars
                        for i in 0..<count {
                            let x = CGFloat(i) * step + step * 0.5
                            let bin = bins[i]
                            let topY = midY - CGFloat(max(0.01, abs(bin.max))) * (midY - 4)
                            let botY = midY + CGFloat(max(0.01, abs(bin.min))) * (midY - 4)
                            var bar = Path()
                            bar.move(to: CGPoint(x: x, y: topY))
                            bar.addLine(to: CGPoint(x: x, y: botY))
                            let isPlayed = x <= playX
                            context.stroke(
                                bar,
                                with: .color(isPlayed ? .accentColor : Color.white.opacity(0.35)),
                                lineWidth: max(1.2, step * 0.72)
                            )
                        }

                        // Playhead
                        var head = Path()
                        head.move(to: CGPoint(x: playX, y: 0))
                        head.addLine(to: CGPoint(x: playX, y: size.height))
                        context.stroke(head, with: .color(.white), lineWidth: 1.5)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard duration > 0 else { return }
                        let frac = max(0.0, min(1.0, value.location.x / geo.size.width))
                        onSeek(frac * duration)
                    }
            )
        }
        .frame(height: 110)
    }
}
