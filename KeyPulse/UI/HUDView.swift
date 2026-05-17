import SwiftUI

struct HUDView: View {
    @ObservedObject var stateMachine: AlertStateMachine
    @ObservedObject var rateEngine: RateEngine
    let onSnooze: () -> Void

    var body: some View {
        switch stateMachine.state {
        case .approaching:
            approachingPill
        case .overThreshold:
            overPanel
        default:
            EmptyView()
        }
    }

    private var approachingPill: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color.orange)
                .frame(width: 8, height: 8)
            Text(rateText)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundColor(.white)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(Color.orange.opacity(0.85))
        )
    }

    private var overPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 10, height: 10)
                Text(rateText)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                Spacer()
            }
            Text("Consider switching to dictation")
                .font(.system(size: 12, weight: .regular, design: .rounded))
                .foregroundColor(.white.opacity(0.92))
            HStack {
                Spacer()
                Button(action: onSnooze) {
                    Text("Snooze")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.18)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(
                    colors: [Color.orange.opacity(0.95), Color.red.opacity(0.95)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
        )
    }

    private var rateText: String {
        let metrics = rateEngine.metrics
        let baseline = metrics.effectiveBaseline
        let pct: Int
        if baseline > 0 {
            pct = Int((metrics.deviationScore * 100).rounded())
        } else {
            pct = 0
        }
        let kpm = Int(metrics.currentRate.rounded())
        return "\(kpm) kpm — \(pct)% of threshold"
    }
}
