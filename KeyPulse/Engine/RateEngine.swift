import Foundation
import Combine

struct RateMetrics: Equatable {
    var currentRate: Double            // kpm over last 5 min
    var fifteenMinAverage: Double      // kpm over last 15 min
    var oneHourAverage: Double         // kpm over last 60 min
    var todayTotal: Int64              // total keystrokes today
    var thirtyDayDailyMean: Double     // average keystrokes per day over last 30 days
    var thisWeekTotal: Int64           // total keystrokes this calendar week
    var priorFourWeekMean: Double      // mean weekly total for prior 4 weeks
    var thirtyDayAverageKpm: Double    // sum(last 30d) / (30 * 1440) — kpm baseline
    var effectiveBaseline: Double      // max(thirtyDayAverageKpm, nudgeFloor)
    var deviationScore: Double         // currentRate / effectiveBaseline, 0 when baseline is 0
    var daysOfDataAvailable: Int
    var isCalibrating: Bool
    var lastUpdated: Date

    static let zero = RateMetrics(
        currentRate: 0,
        fifteenMinAverage: 0,
        oneHourAverage: 0,
        todayTotal: 0,
        thirtyDayDailyMean: 0,
        thisWeekTotal: 0,
        priorFourWeekMean: 0,
        thirtyDayAverageKpm: 0,
        effectiveBaseline: 0,
        deviationScore: 0,
        daysOfDataAvailable: 0,
        isCalibrating: true,
        lastUpdated: .distantPast
    )
}

final class RateEngine: ObservableObject {
    @Published private(set) var metrics: RateMetrics = .zero

    private let store: BucketStorage
    private let settings: AppSettings
    private let clock: Clock
    private let calendar: Calendar

    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "com.keypulse.rateengine", qos: .utility)

    init(store: BucketStorage, settings: AppSettings, clock: Clock = SystemClock(), calendar: Calendar = .current) {
        self.store = store
        self.settings = settings
        self.clock = clock
        self.calendar = calendar
    }

    func start(interval: TimeInterval = 30) {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: interval, leeway: .seconds(1))
        t.setEventHandler { [weak self] in self?.refresh() }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    /// Recompute metrics synchronously. Used by both the timer and tests.
    func refresh() {
        do {
            let computed = try computeMetrics()
            DispatchQueue.main.async { [weak self] in
                self?.metrics = computed
            }
        } catch {
            // Treat read failures as no-op; existing metrics remain.
        }
    }

    /// Synchronous computation that returns metrics directly. Used in tests where we want
    /// deterministic results without a hop to the main queue.
    func computeMetrics() throws -> RateMetrics {
        let now = clock.now()
        let nowTimestamp = Int64(now.timeIntervalSince1970)

        // Window sums via SQL aggregates — never load full ranges into memory.
        let fiveMinSum = try store.sumBuckets(
            from: nowTimestamp - 5 * 60,
            to: nowTimestamp
        )
        let fifteenMinSum = try store.sumBuckets(
            from: nowTimestamp - 15 * 60,
            to: nowTimestamp
        )
        let oneHourSum = try store.sumBuckets(
            from: nowTimestamp - 60 * 60,
            to: nowTimestamp
        )
        let thirtyDaySum = try store.sumBuckets(
            from: nowTimestamp - 30 * 24 * 60 * 60,
            to: nowTimestamp
        )

        // Today total
        let startOfToday = calendar.startOfDay(for: now)
        let todayStartTs = Int64(startOfToday.timeIntervalSince1970)
        let todayTotal = try store.sumBuckets(from: todayStartTs, to: nowTimestamp)

        // 30-day daily mean uses the prior 30 calendar days (excluding today) so today's
        // partial total isn't compared against itself.
        let priorThirtyDaysStart = calendar.date(byAdding: .day, value: -30, to: startOfToday) ?? startOfToday
        let priorThirtyDaysStartTs = Int64(priorThirtyDaysStart.timeIntervalSince1970)
        let priorThirtyDaysSum = try store.sumBuckets(from: priorThirtyDaysStartTs, to: todayStartTs)

        // This week total
        let weekInterval = calendar.dateInterval(of: .weekOfYear, for: now)
        let thisWeekStart = weekInterval?.start ?? startOfToday
        let thisWeekStartTs = Int64(thisWeekStart.timeIntervalSince1970)
        let thisWeekTotal = try store.sumBuckets(from: thisWeekStartTs, to: nowTimestamp)

        // Prior 4 week total (4 calendar weeks immediately preceding this week)
        let priorFourWeekStart = calendar.date(byAdding: .weekOfYear, value: -4, to: thisWeekStart) ?? thisWeekStart
        let priorFourWeekStartTs = Int64(priorFourWeekStart.timeIntervalSince1970)
        let priorFourWeekSum = try store.sumBuckets(from: priorFourWeekStartTs, to: thisWeekStartTs)

        // Calibration window: determine days of data available, with 14-day-gap recalibration.
        let daysAvailable = try computeDaysOfDataAvailable(now: now)
        let isCalibrating = daysAvailable < 3

        let currentRate = Double(fiveMinSum) / 5.0
        let fifteenMinAverage = Double(fifteenMinSum) / 15.0
        let oneHourAverage = Double(oneHourSum) / 60.0
        let thirtyDayDailyMean = Double(priorThirtyDaysSum) / 30.0
        let priorFourWeekMean = Double(priorFourWeekSum) / 4.0
        let thirtyDayAverageKpm = Double(thirtyDaySum) / Double(30 * 24 * 60)

        let floor = settings.nudgeFloor
        let effectiveBaseline: Double
        if let floor = floor {
            effectiveBaseline = max(thirtyDayAverageKpm, floor)
        } else {
            effectiveBaseline = thirtyDayAverageKpm
        }

        let deviationScore: Double
        if effectiveBaseline > 0 {
            deviationScore = currentRate / effectiveBaseline
        } else {
            deviationScore = 0
        }

        return RateMetrics(
            currentRate: currentRate,
            fifteenMinAverage: fifteenMinAverage,
            oneHourAverage: oneHourAverage,
            todayTotal: todayTotal,
            thirtyDayDailyMean: thirtyDayDailyMean,
            thisWeekTotal: thisWeekTotal,
            priorFourWeekMean: priorFourWeekMean,
            thirtyDayAverageKpm: thirtyDayAverageKpm,
            effectiveBaseline: effectiveBaseline,
            deviationScore: deviationScore,
            daysOfDataAvailable: daysAvailable,
            isCalibrating: isCalibrating,
            lastUpdated: now
        )
    }

    /// Count of distinct calendar days with at least one bucket since the most recent
    /// 14-day gap. If the most recent bucket is itself more than 14 days old, returns 0.
    private func computeDaysOfDataAvailable(now: Date) throws -> Int {
        let lookbackStart = calendar.date(byAdding: .day, value: -60, to: now) ?? now
        let lookbackStartTs = Int64(lookbackStart.timeIntervalSince1970)
        // Include the current minute so a bucket flushed at exactly "now" still counts
        // toward today's calendar-day total.
        let upperTs = Int64(now.addingTimeInterval(60).timeIntervalSince1970)
        let days = try store.distinctDays(from: lookbackStartTs, to: upperTs, calendar: calendar)
        guard !days.isEmpty else { return 0 }

        // Recalibration trigger: most recent bucket > 14 days ago.
        if let mostRecent = try store.mostRecentBucketTimestamp() {
            let mostRecentDate = Date(timeIntervalSince1970: TimeInterval(mostRecent))
            let daysSinceMostRecent = calendar.dateComponents([.day], from: mostRecentDate, to: now).day ?? 0
            if daysSinceMostRecent > 14 {
                return 0
            }
        }

        // Walk backward from latest day, stop counting when a gap > 14 days appears between
        // a day and its predecessor in the activity sequence.
        let sortedDescending = days.sorted(by: >)
        var count = 1
        for i in 1..<sortedDescending.count {
            let later = sortedDescending[i - 1]
            let earlier = sortedDescending[i]
            let gap = calendar.dateComponents([.day], from: earlier, to: later).day ?? 0
            if gap > 14 { break }
            count += 1
        }
        return count
    }
}
