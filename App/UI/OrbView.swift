import SwiftUI

/// 会話の状態を表す丸。聞いている間は声の大きさで膨らみ、考えている間は回り、話している間は波紋が広がる。
struct OrbView: View {
    let phase: ConversationPhase
    let level: Double
    var size: CGFloat = 132

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: phase == .idle)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let color = Theme.color(for: phase)
            ZStack {
                switch phase {
                case .speaking:
                    ForEach(0..<3, id: \.self) { i in
                        let progress = (t * 0.6 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                        Circle()
                            .stroke(color.opacity(0.45 * (1 - progress)), lineWidth: 3)
                            .scaleEffect(0.72 + progress * 0.5)
                    }
                case .listening:
                    Circle()
                        .fill(color.opacity(0.14))
                        .scaleEffect(0.78 + level * 0.42)
                    Circle()
                        .stroke(color.opacity(0.35), lineWidth: 2)
                        .scaleEffect(0.86 + 0.03 * sin(t * 2.4))
                case .thinking:
                    Circle()
                        .trim(from: 0, to: 0.72)
                        .stroke(AngularGradient(colors: [color.opacity(0), color], center: .center),
                                style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.radians(t * 4))
                        .scaleEffect(0.92)
                case .idle:
                    Circle()
                        .stroke(color.opacity(0.25), lineWidth: 2)
                        .scaleEffect(0.86)
                }
                Circle()
                    .fill(RadialGradient(colors: [color.opacity(0.95), color.opacity(0.7)],
                                         center: .topLeading, startRadius: 4, endRadius: size * 0.6))
                    .scaleEffect(coreScale(t))
                    .shadow(color: color.opacity(0.35), radius: 14, y: 6)
                Image(systemName: symbol)
                    .font(.system(size: size * 0.2, weight: .semibold))
                    .foregroundStyle(.white)
                    .scaleEffect(coreScale(t))
            }
            .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(phase.label)
    }

    private var symbol: String {
        switch phase {
        case .idle: return "mic.slash.fill"
        case .listening: return "mic.fill"
        case .thinking: return "ellipsis"
        case .speaking: return "waveform"
        }
    }

    private func coreScale(_ t: TimeInterval) -> CGFloat {
        switch phase {
        case .idle: return 0.62
        case .listening: return 0.62 + level * 0.1
        case .thinking: return 0.6 + 0.02 * sin(t * 3)
        case .speaking: return 0.64 + 0.025 * sin(t * 7)
        }
    }
}
