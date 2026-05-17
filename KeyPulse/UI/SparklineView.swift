import SwiftUI

/// Renders a 24-hour sparkline of today's keystrokes-per-hour.
struct SparklineView: View {
    let hourlyTotals: [Int]  // 24 entries, today's totals per hour
    let currentHour: Int

    var body: some View {
        GeometryReader { geo in
            let maxValue = max(hourlyTotals.max() ?? 1, 1)
            let count = hourlyTotals.count
            let width = geo.size.width
            let height = geo.size.height
            let stepX = count > 1 ? width / CGFloat(count - 1) : width
            Path { path in
                for (index, value) in hourlyTotals.enumerated() {
                    let x = CGFloat(index) * stepX
                    let normalized = CGFloat(value) / CGFloat(maxValue)
                    let y = height - normalized * height
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))

            if currentHour >= 0, currentHour < count {
                let x = CGFloat(currentHour) * stepX
                Path { path in
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: height))
                }
                .stroke(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
        }
    }
}
