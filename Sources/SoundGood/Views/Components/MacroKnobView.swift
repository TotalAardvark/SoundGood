import SwiftUI

struct MacroKnobView: View {
    let title: String
    let subtitle: String
    @Binding var value: Double // 0.0 ... 1.0
    var accentColor: Color = .accentColor
    var onTap: (() -> Void)? = nil
    var onChange: () -> Void

    @State private var dragStartValue: Double?
    @State private var didDrag = false

    private var angleDegrees: Double {
        // Sweep from -135° to +135°
        -135.0 + value * 270.0
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                // Background arc
                Circle()
                    .trim(from: 0.125, to: 0.875)
                    .stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(90))

                // Active arc
                Circle()
                    .trim(from: 0.125, to: 0.125 + value * 0.75)
                    .stroke(accentColor, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(90))

                // Inner dial
                Circle()
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .frame(width: 62, height: 62)
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2)

                // Pointer tick
                Capsule()
                    .fill(accentColor)
                    .frame(width: 3.5, height: 18)
                    .offset(y: -18)
                    .rotationEffect(.degrees(angleDegrees))

                Text("\(Int((value * 100).rounded()))%")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)
            }
            .frame(width: 84, height: 84)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        if dragStartValue == nil {
                            dragStartValue = value
                            didDrag = false
                        }
                        if abs(gesture.translation.height) > 3 || abs(gesture.translation.width) > 3 {
                            didDrag = true
                        }
                        if didDrag {
                            let delta = -gesture.translation.height / 140.0
                            let next = max(0.0, min(1.0, (dragStartValue ?? value) + delta))
                            if next != value {
                                value = next
                                onChange()
                            }
                        }
                    }
                    .onEnded { _ in
                        if !didDrag {
                            onTap?()
                        }
                        dragStartValue = nil
                        didDrag = false
                    }
            )

            VStack(spacing: 2) {
                Text(title)
                    .font(.headline)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }
}
