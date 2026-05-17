import XCTest

#if canImport(KeyPulseCore)
@testable import KeyPulseCore
#else
@testable import KeyPulse
#endif

final class RateEngineTests: XCTestCase {

    private var store: DatabaseManager!
    private var settings: AppSettings!
    private var clock: TestClock!
    private var engine: RateEngine!

    override func setUp() {
        super.setUp()
        store = try! DatabaseManager.makeInMemory()
        settings = AppSettings.ephemeral()
        clock = TestClock(referenceDate)
        engine = RateEngine(store: store, settings: settings, clock: clock, calendar: testCalendar)
    }

    override func tearDown() {
        engine = nil
        clock = nil
        settings = nil
        store = nil
        super.tearDown()
    }

    // MARK: - Current rate

    func testCurrentRateEmptyDatabase() throws {
        let metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.currentRate, 0)
    }

    func testCurrentRateFiveMinuteWindow() throws {
        // 5 minute buckets of 100 keystrokes each → 500 keys / 5 min = 100 kpm
        for offset in 1...5 {
            try store.writeBuckets([(clock.now().addingTimeInterval(TimeInterval(-offset * 60)), 100)])
        }
        let metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.currentRate, 100, accuracy: 0.0001)
    }

    func testCurrentRateExcludesOldBuckets() throws {
        // Bucket 6 minutes ago must not be counted in 5-min window
        try store.writeBuckets([(clock.now().addingTimeInterval(-6 * 60), 500)])
        let metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.currentRate, 0)
    }

    // MARK: - Display baselines

    func testFifteenMinuteAverage() throws {
        // 15 buckets of 60 keystrokes each → 900 / 15 = 60 kpm
        for offset in 1...15 {
            try store.writeBuckets([(clock.now().addingTimeInterval(TimeInterval(-offset * 60)), 60)])
        }
        let metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.fifteenMinAverage, 60, accuracy: 0.0001)
    }

    func testHourlyAverage() throws {
        // 60 buckets of 30 keystrokes each → 1800 / 60 = 30 kpm
        for offset in 1...60 {
            try store.writeBuckets([(clock.now().addingTimeInterval(TimeInterval(-offset * 60)), 30)])
        }
        let metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.oneHourAverage, 30, accuracy: 0.0001)
    }

    func testDailyAverageVsThirtyDayMean() throws {
        // Today: 5 minutes since midnight assumed-elapsed; write a single 1000-keystroke bucket.
        // 30-day prior daily mean: 30 days × 600 keystrokes = 18000 over 30 = 600 per day.
        let startOfToday = testCalendar.startOfDay(for: clock.now())
        try store.writeBuckets([(startOfToday.addingTimeInterval(60), 1000)])
        // Spread 30 days of historical data
        for day in 1...30 {
            let d = testCalendar.date(byAdding: .day, value: -day, to: clock.now())!
            try store.writeBuckets([(d, 600)])
        }
        let metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.todayTotal, 1000)
        XCTAssertEqual(metrics.thirtyDayDailyMean, 600, accuracy: 1.0)
    }

    func testWeeklyAverageVsPriorFourWeeks() throws {
        // This week: 1 bucket of 700.
        let weekStart = testCalendar.dateInterval(of: .weekOfYear, for: clock.now())!.start
        try store.writeBuckets([(weekStart.addingTimeInterval(60), 700)])
        // Each of the 4 prior weeks: 1 bucket of 800.
        for weekOffset in 1...4 {
            let priorWeekStart = testCalendar.date(byAdding: .weekOfYear, value: -weekOffset, to: weekStart)!
            try store.writeBuckets([(priorWeekStart.addingTimeInterval(60), 800)])
        }
        let metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.thisWeekTotal, 700)
        XCTAssertEqual(metrics.priorFourWeekMean, 800, accuracy: 0.1)
    }

    func testThirtyDayRollingAverage() throws {
        // 30 buckets, one per day at noon, each with 60 keystrokes.
        // total = 1800 keys; baseline kpm = 1800 / (30*1440) = 0.04167 kpm
        for day in 1...30 {
            let d = testCalendar.date(byAdding: .day, value: -day, to: clock.now())!
            try store.writeBuckets([(d, 60)])
        }
        // Add a bucket 31 days ago — must NOT be included
        let outside = testCalendar.date(byAdding: .day, value: -31, to: clock.now())!
        try store.writeBuckets([(outside, 10_000)])

        let metrics = try engine.computeMetrics()
        let expected = 1800.0 / Double(30 * 24 * 60)
        XCTAssertEqual(metrics.thirtyDayAverageKpm, expected, accuracy: 1e-4)
    }

    // MARK: - Effective baseline

    func testEffectiveBaselineWithFloor() throws {
        for day in 1...30 {
            let d = testCalendar.date(byAdding: .day, value: -day, to: clock.now())!
            try store.writeBuckets([(d, 60)])  // baseline ~0.04 kpm
        }
        settings.nudgeFloor = 50.0
        let metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.effectiveBaseline, 50.0, accuracy: 0.0001)
    }

    func testEffectiveBaselineWithoutFloor() throws {
        for day in 1...30 {
            let d = testCalendar.date(byAdding: .day, value: -day, to: clock.now())!
            try store.writeBuckets([(d, 60)])
        }
        settings.nudgeFloor = nil
        let metrics = try engine.computeMetrics()
        let expected = 1800.0 / Double(30 * 24 * 60)
        XCTAssertEqual(metrics.effectiveBaseline, expected, accuracy: 1e-4)
    }

    func testEffectiveBaselineFloorBelowAverage() throws {
        // Make 30-day average dominate the floor. Inject high-volume historical data so
        // the 30-day kpm exceeds 1.0 — 30*1440*2 = 86400 keys → 2 kpm exactly.
        for day in 1...30 {
            let d = testCalendar.date(byAdding: .day, value: -day, to: clock.now())!
            // 1440 buckets per day × 2 keys each = 2880 per day — overkill, just write a chunky single bucket.
            try store.writeBuckets([(d, 60 * 24 * 2)])
        }
        settings.nudgeFloor = 0.5
        let metrics = try engine.computeMetrics()
        XCTAssertGreaterThan(metrics.thirtyDayAverageKpm, 0.5)
        XCTAssertEqual(metrics.effectiveBaseline, metrics.thirtyDayAverageKpm, accuracy: 1e-6)
    }

    // MARK: - Days of data / calibration

    func testDaysOfDataAvailableZero() throws {
        let metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.daysOfDataAvailable, 0)
    }

    func testDaysOfDataAvailablePartial() throws {
        // 1 day of data
        try store.writeBuckets([(clock.now().addingTimeInterval(-60), 100)])
        var metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.daysOfDataAvailable, 1)

        // 2 days of data — yesterday at noon
        let yesterday = testCalendar.date(byAdding: .day, value: -1, to: clock.now())!
        try store.writeBuckets([(yesterday, 100)])
        metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.daysOfDataAvailable, 2)
    }

    func testIsCalibrating3Days() throws {
        // 2 days → calibrating
        try store.writeBuckets([
            (clock.now().addingTimeInterval(-60), 100),
            (testCalendar.date(byAdding: .day, value: -1, to: clock.now())!, 100)
        ])
        var metrics = try engine.computeMetrics()
        XCTAssertTrue(metrics.isCalibrating)

        // 3 days → not calibrating
        let twoDaysAgo = testCalendar.date(byAdding: .day, value: -2, to: clock.now())!
        try store.writeBuckets([(twoDaysAgo, 100)])
        metrics = try engine.computeMetrics()
        XCTAssertFalse(metrics.isCalibrating)
    }

    func testRecalibrationAfter14DayGap() throws {
        // Write old data — 4 distinct days, 20 days ago.
        for offset in 20...23 {
            let d = testCalendar.date(byAdding: .day, value: -offset, to: clock.now())!
            try store.writeBuckets([(d, 100)])
        }
        let metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.daysOfDataAvailable, 0, "Gap > 14 days resets calibration window")
        XCTAssertTrue(metrics.isCalibrating)
    }
}
