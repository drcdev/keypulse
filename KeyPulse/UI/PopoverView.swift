import SwiftUI

struct PopoverView: View {
    @ObservedObject var rateEngine: RateEngine
    @ObservedObject var stateMachine: AlertStateMachine
    @ObservedObject var settings: AppSettings
    let store: BucketStorage
    let clock: Clock

    let onShowSettings: () -> Void
    let onQuit: () -> Void

    @State private var hourlyTotals: [Int] = Array(repeating: 0, count: 24)
    @State private var currentHour: Int = Calendar.current.component(.hour, from: Date())

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if rateEngine.metrics.isCalibrating {
                calibrationBanner
            }
            comparisonTable
            sparklineSection
            controls
        }
        .padding(14)
        .frame(width: 320)
        .onAppear(perform: refreshSparkline)
        .onReceive(rateEngine.$metrics) { _ in refreshSparkline() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(Int(rateEngine.metrics.currentRate.rounded())) kpm")
                .font(.system(size: 28, weight: .bold, design: .rounded))
            Text(stateLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)
                .textCase(.uppercase)
        }
    }

    private var stateLabel: String {
        switch stateMachine.state {
        case .calibrating: return "calibrating"
        case .normal: return "normal"
        case .approaching: return "approaching"
        case .overThreshold: return "over threshold"
        case .snoozed: return "snoozed"
        }
    }

    private var calibrationBanner: some View {
        let days = rateEngine.metrics.daysOfDataAvailable
        return HStack(spacing: 8) {
            Image(systemName: "hourglass")
                .foregroundColor(.orange)
            Text("Calibrating — \(days)/3 days until nudges activate")
                .font(.system(size: 12, weight: .medium))
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
    }

    private var comparisonTable: some View {
        let m = rateEngine.metrics
        return VStack(spacing: 6) {
            row(label: "15-min avg", value: kpmString(m.fifteenMinAverage), delta: delta(m.currentRate, m.fifteenMinAverage))
            row(label: "1-hour avg", value: kpmString(m.oneHourAverage), delta: delta(m.currentRate, m.oneHourAverage))
            row(label: "Today", value: "\(m.todayTotal) keys", delta: delta(Double(m.todayTotal), m.thirtyDayDailyMean))
            row(label: "This week", value: "\(m.thisWeekTotal) keys", delta: delta(Double(m.thisWeekTotal), m.priorFourWeekMean))
            row(label: "30-day baseline", value: kpmString(m.thirtyDayAverageKpm), delta: nil)
        }
    }

    private func row(label: String, value: String, delta: (String, Color)?) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
            if let (deltaText, color) = delta {
                Text(deltaText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(color)
                    .frame(width: 56, alignment: .trailing)
            } else {
                Text("")
                    .frame(width: 56, alignment: .trailing)
            }
        }
    }

    private func kpmString(_ rate: Double) -> String {
        String(format: "%.1f kpm", rate)
    }

    private func delta(_ current: Double, _ baseline: Double) -> (String, Color)? {
        guard baseline > 0 else { return nil }
        let pct = ((current - baseline) / baseline) * 100
        let arrow: String
        let color: Color
        if pct > 5 { arrow = "▲"; color = .red }
        else if pct < -5 { arrow = "▼"; color = .green }
        else { arrow = "—"; color = .secondary }
        return ("\(arrow) \(Int(abs(pct).rounded()))%", color)
    }

    private var sparklineSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Today by hour")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)
                .textCase(.uppercase)
            SparklineView(hourlyTotals: hourlyTotals, currentHour: currentHour)
                .frame(height: 48)
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if stateMachine.state == .approaching || stateMachine.state == .overThreshold {
                Button("Snooze \(settings.snoozeDurationMinutes)m") { stateMachine.snooze() }
            }
            Spacer()
            Button("Settings…", action: onShowSettings)
            Button("Quit", action: onQuit)
        }
    }

    // MARK: - Sparkline loader

    private func refreshSparkline() {
        let calendar = Calendar.current
        let now = clock.now()
        let startOfDay = calendar.startOfDay(for: now)
        currentHour = calendar.component(.hour, from: now)
        let startTs = Int64(startOfDay.timeIntervalSince1970)
        let endTs = Int64(now.timeIntervalSince1970)
        DispatchQueue.global(qos: .utility).async {
            var totals = Array(repeating: 0, count: 24)
            if let buckets = try? store.buckets(from: startTs, to: endTs) {
                for bucket in buckets {
                    let hour = calendar.component(.hour, from: bucket.date)
                    if hour >= 0 && hour < 24 {
                        totals[hour] += Int(bucket.count)
                    }
                }
            }
            DispatchQueue.main.async {
                hourlyTotals = totals
            }
        }
    }
}
