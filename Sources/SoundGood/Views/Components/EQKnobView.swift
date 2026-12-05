import SwiftUI

struct EQKnobView: View {
    let label: String
    let valueText: String
    @Binding var normalizedValue: Double // 0.0 ... 1.0
    var accentColor: Color = .orange
    var isEnabled: Bool = true

    @State private var dragStartValue: Double?

    private var angleDegrees: Double {
        -135.0 + max(0.0, min(1.0, normalizedValue)) * 270.0
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle()
                    .trim(from: 0.125, to: 0.875)
                    .stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(90))

                Circle()
                    .trim(from: 0.125, to: 0.125 + max(0.0, min(1.0, normalizedValue)) * 0.75)
                    .stroke(isEnabled ? accentColor : Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(90))

                Circle()
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .frame(width: 40, height: 40)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)

                Capsule()
                    .fill(isEnabled ? accentColor : Color.secondary.opacity(0.5))
                    .frame(width: 2.5, height: 12)
                    .offset(y: -12)
                    .rotationEffect(.degrees(angleDegrees))

                Text(valueText)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isEnabled ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(width: 54, height: 54)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard isEnabled else { return }
                        if dragStartValue == nil {
                            dragStartValue = normalizedValue
                        }
                        let delta = -gesture.translation.height / 140.0
                        let next = max(0.0, min(1.0, (dragStartValue ?? normalizedValue) + delta))
                        if next != normalizedValue {
                            normalizedValue = next
                        }
                    }
                    .onEnded { _ in
                        dragStartValue = nil
                    }
            )

            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(height: 82)
        .opacity(isEnabled ? 1.0 : 0.5)
    }
}
