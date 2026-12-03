import SoundGoodCore
import SwiftUI

/// Standard green-yellow-blue dB meter for module Input and Output levels.
struct DualDBMeterView: View {
    let reading: ModuleMeterReading

    var body: some View {
        HStack(spacing: 14) {
            SingleDBMeterBar(label: "IN", db: reading.inputDB)
            SingleDBMeterBar(label: "OUT", db: reading.outputDB)
        }
        .padding(10)
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct SingleDBMeterBar: View {
    let label: String
    let db: Double

    /// Normalize [-60 dB ... 0 dB] -> [0 ... 1]
    private var normalized: Double {
        max(0.0, min(1.0, (db + 60.0) / 60.0))
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)

            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.white.opacity(0.08))

                    // Segmented green -> yellow -> blue meter gradient
                    RoundedRectangle(cornerRadius: 4)
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: .green, location: 0.0),
                                    .init(color: .green, location: 0.65),
                                    .init(color: .yellow, location: 0.85),
                                    .init(color: .blue, location: 1.0)
                                ],
                                startPoint: .bottom,
                                endPoint: .top
                            )
                        )
                        .frame(height: max(2, geo.size.height * normalized))
                        .animation(.linear(duration: 0.05), value: normalized)
                }
            }
            .frame(width: 18, height: 140)

            Text(String(format: "%.1f", db))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 34)
        }
    }
}
