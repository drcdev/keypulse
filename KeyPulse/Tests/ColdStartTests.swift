import XCTest

#if canImport(KeyPulseCore)
@testable import KeyPulseCore
#else
@testable import KeyPulse
#endif

final class ColdStartTests: XCTestCase {

    private var store: DatabaseManager!
    private var settings: AppSettings!
    private var clock: TestClock!
    private var engine: RateEngine!
    private var machine: AlertStateMachine!
    private var sound: RecordingSoundPlayer!

    override func setUp() {
        super.setUp()
        store = try! DatabaseManager.makeInMemory()
        settings = AppSettings.ephemeral()
        settings.workingHoursStartMinutes = 0
        settings.workingHoursEndMinutes = 24 * 60 - 1
        clock = TestClock(referenceDate)
        engine = RateEngine(store: store, settings: settings, clock: clock, calendar: testCalendar)
        sound = RecordingSoundPlayer()
        machine = AlertStateMachine(settings: settings, clock: clock, calendar: testCalendar, soundPlayer: sound)
    }

    private func evaluateNow() throws {
        let metrics = try engine.computeMetrics()
        machine.evaluate(metrics: metrics)
    }

    // MARK: - Nudge suppression by days of data

    func testNudgesSuppressedWithZeroDays() throws {
        // Even with a synthetic floor, no data means calibrating.
        settings.nudgeFloor = 50
        try evaluateNow()
        XCTAssertEqual(machine.state, .calibrating)
        XCTAssertEqual(sound.approachingPlays, 0)
        XCTAssertEqual(sound.overThresholdPlays, 0)
    }

    func testNudgesSuppressedWithOneDayOfData() throws {
        try store.writeBuckets([(clock.now().addingTimeInterval(-60), 5000)])
        settings.nudgeFloor = 1
        try evaluateNow()
        XCTAssertEqual(machine.state, .calibrating)
    }

    func testNudgesSuppressedWithTwoDaysOfData() throws {
        try store.writeBuckets([
            (clock.now().addingTimeInterval(-60), 5000),
            (testCalendar.date(byAdding: .day, value: -1, to: clock.now())!, 5000)
        ])
        settings.nudgeFloor = 1
        try evaluateNow()
        XCTAssertEqual(machine.state, .calibrating)
    }

    func testNudgesActivateWithThreeDaysOfData() throws {
        // 3 distinct calendar days with data
        for offset in 0...2 {
            let d = testCalendar.date(byAdding: .day, value: -offset, to: clock.now())!
            try store.writeBuckets([(d, 1000)])
        }
        // Burst in the last 5 minutes that exceeds floor
        for minute in 1...5 {
            try store.writeBuckets([(clock.now().addingTimeInterval(TimeInterval(-minute * 60)), 500)])
        }
        settings.nudgeFloor = 10  // ensures effective baseline is 10 kpm
        try evaluateNow()
        XCTAssertNotEqual(machine.state, .calibrating)
        // 5 minutes × 500 / 5 = 500 kpm vs baseline 10 = 50x → overThreshold
        XCTAssertEqual(machine.state, .overThreshold)
    }

    // MARK: - Calibration banner

    func testCalibrationBannerShownDuringColdStart() throws {
        try store.writeBuckets([(clock.now().addingTimeInterval(-60), 100)])
        let metrics = try engine.computeMetrics()
        XCTAssertTrue(metrics.isCalibrating)
        XCTAssertLessThan(metrics.daysOfDataAvailable, 3)
    }

    func testCalibrationBannerHiddenAfterThreeDays() throws {
        for offset in 0...2 {
            let d = testCalendar.date(byAdding: .day, value: -offset, to: clock.now())!
            try store.writeBuckets([(d, 100)])
        }
        let metrics = try engine.computeMetrics()
        XCTAssertFalse(metrics.isCalibrating)
        XCTAssertGreaterThanOrEqual(metrics.daysOfDataAvailable, 3)
    }

    // MARK: - Recalibration

    func testRecalibrationTriggeredByFourteenDayGap() throws {
        // Establish 5 days of older data, then a 15-day gap, then nothing recent.
        for offset in 15...19 {
            let d = testCalendar.date(byAdding: .day, value: -offset, to: clock.now())!
            try store.writeBuckets([(d, 100)])
        }
        let metrics = try engine.computeMetrics()
        XCTAssertTrue(metrics.isCalibrating)
        XCTAssertEqual(metrics.daysOfDataAvailable, 0)
    }

    func testRecalibrationRequiresThreeNewDays() throws {
        // Old block of data
        for offset in 20...23 {
            let d = testCalendar.date(byAdding: .day, value: -offset, to: clock.now())!
            try store.writeBuckets([(d, 100)])
        }
        // Two new days after the gap (today and yesterday)
        for offset in 0...1 {
            let d = testCalendar.date(byAdding: .day, value: -offset, to: clock.now())!
            try store.writeBuckets([(d, 100)])
        }
        let metrics = try engine.computeMetrics()
        XCTAssertTrue(metrics.isCalibrating, "Two new days after a 14-day gap is still calibrating")
    }

    // MARK: - No seed rate baked in

    func testNoSeedRateUsedAtAnyPoint() throws {
        // With empty data, baseline must be 0, not some hardcoded number.
        let metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.thirtyDayAverageKpm, 0)
        XCTAssertEqual(metrics.effectiveBaseline, 0)
        XCTAssertEqual(metrics.currentRate, 0)
        XCTAssertEqual(metrics.deviationScore, 0)
        XCTAssertEqual(metrics.todayTotal, 0)
        XCTAssertEqual(metrics.priorFourWeekMean, 0)
    }
}
