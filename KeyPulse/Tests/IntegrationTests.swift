import XCTest

#if canImport(KeyPulseCore)
@testable import KeyPulseCore
#else
@testable import KeyPulse
#endif

/// End-to-end tests that wire together EventTapManager / DatabaseManager / RateEngine /
/// AlertStateMachine without exercising the actual CGEventTap (which requires
/// Accessibility permission). The integration is on the data pipeline only.
final class IntegrationTests: XCTestCase {

    private var store: DatabaseManager!
    private var settings: AppSettings!
    private var clock: TestClock!

    override func setUp() {
        super.setUp()
        store = try! DatabaseManager.makeInMemory()
        settings = AppSettings.ephemeral()
        settings.workingHoursStartMinutes = 0
        settings.workingHoursEndMinutes = 24 * 60 - 1
        clock = TestClock(referenceDate)
    }

    func testKeystrokeCounterIncrementsAndFlushesToDatabase() throws {
        let tap = EventTapManager(store: store, clock: clock)
        for _ in 0..<250 {
            tap.incrementCounter()
        }
        tap.flush()
        let buckets = try store.buckets(from: 0, to: .max)
        XCTAssertEqual(buckets.count, 1)
        XCTAssertEqual(buckets[0].count, 250)
        XCTAssertEqual(buckets[0].timestamp, MinuteBucket.startOfMinute(clock.now()))
    }

    func testMultipleFlushesInSameMinuteAggregate() throws {
        let tap = EventTapManager(store: store, clock: clock)
        tap.incrementCounter()
        tap.incrementCounter()
        tap.flush()
        tap.incrementCounter()
        tap.incrementCounter()
        tap.incrementCounter()
        tap.flush()
        let buckets = try store.buckets(from: 0, to: .max)
        XCTAssertEqual(buckets.count, 1)
        XCTAssertEqual(buckets[0].count, 5)
    }

    func testRateEngineReadsFromDatabase() throws {
        for offset in 1...5 {
            try store.writeBuckets([(clock.now().addingTimeInterval(TimeInterval(-offset * 60)), 200)])
        }
        let engine = RateEngine(store: store, settings: settings, clock: clock, calendar: testCalendar)
        let metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.currentRate, 200, accuracy: 0.0001)
    }

    func testAlertStateChangesDrivenByRateEngine() throws {
        // 3 distinct calendar days so we are out of calibration
        for offset in 0...2 {
            let d = testCalendar.date(byAdding: .day, value: -offset, to: clock.now())!
            try store.writeBuckets([(d, 100)])
        }
        // 5 minutes of intense typing right up to now
        for minute in 1...5 {
            try store.writeBuckets([(clock.now().addingTimeInterval(TimeInterval(-minute * 60)), 600)])
        }
        settings.nudgeFloor = 50  // forces effective baseline to 50 kpm
        let engine = RateEngine(store: store, settings: settings, clock: clock, calendar: testCalendar)
        let machine = AlertStateMachine(
            settings: settings,
            clock: clock,
            calendar: testCalendar,
            soundPlayer: RecordingSoundPlayer()
        )
        let metrics = try engine.computeMetrics()
        machine.evaluate(metrics: metrics)
        XCTAssertEqual(machine.state, .overThreshold)
    }

    func testSettingsChangePropagateToStateMachine() throws {
        // Set up 3 days of data with a moderate current rate, baseline 0 + floor = controls everything.
        for offset in 0...2 {
            let d = testCalendar.date(byAdding: .day, value: -offset, to: clock.now())!
            try store.writeBuckets([(d, 100)])
        }
        for minute in 1...5 {
            try store.writeBuckets([(clock.now().addingTimeInterval(TimeInterval(-minute * 60)), 200)])
        }
        settings.nudgeFloor = 100  // rate 200 vs 100 = 2.0 → over
        let engine = RateEngine(store: store, settings: settings, clock: clock, calendar: testCalendar)
        let machine = AlertStateMachine(
            settings: settings,
            clock: clock,
            calendar: testCalendar,
            soundPlayer: RecordingSoundPlayer()
        )
        machine.evaluate(metrics: try engine.computeMetrics())
        XCTAssertEqual(machine.state, .overThreshold)

        // Raise the floor so baseline > current → normal
        settings.nudgeFloor = 1000  // rate 200 vs 1000 = 0.2 → normal
        machine.evaluate(metrics: try engine.computeMetrics())
        // First eval after high → low: anti-flap keeps it over for one more cycle
        XCTAssertEqual(machine.state, .overThreshold)
        for _ in 0..<AlertStateMachine.antiFlapCyclesRequired {
            machine.evaluate(metrics: try engine.computeMetrics())
        }
        XCTAssertEqual(machine.state, .normal)
    }

    func testDataPrunedOnLaunch() throws {
        // 95 days ago bucket — should be pruned with 90 day retention
        let ninetyFive = clock.now().addingTimeInterval(-TimeInterval(95 * 24 * 60 * 60))
        let yesterday = clock.now().addingTimeInterval(-86_400)
        try store.writeBuckets([(ninetyFive, 100), (yesterday, 100)])
        let cutoff = Int64(clock.now().addingTimeInterval(-TimeInterval(90 * 24 * 60 * 60)).timeIntervalSince1970)
        try store.pruneOldRecords(olderThan: cutoff)
        let buckets = try store.buckets(from: 0, to: .max)
        XCTAssertEqual(buckets.count, 1)
        XCTAssertGreaterThan(buckets[0].timestamp, cutoff)
    }
}
