import XCTest

#if canImport(KeyPulseCore)
@testable import KeyPulseCore
#else
@testable import KeyPulse
#endif

final class NudgeFloorTests: XCTestCase {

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

    func testFloorUnsetByDefault() {
        XCTAssertNil(settings.nudgeFloor)
    }

    func testFloorEnforcedWhenSet() throws {
        // Empty database → 30-day baseline 0; floor must be the effective baseline.
        settings.nudgeFloor = 80
        let metrics = try engine.computeMetrics()
        XCTAssertEqual(metrics.effectiveBaseline, 80, accuracy: 1e-6)
    }

    func testFloorIgnoredWhenAverageIsHigher() throws {
        // Push 30-day average over the floor.
        for day in 1...30 {
            let d = testCalendar.date(byAdding: .day, value: -day, to: clock.now())!
            // ~1.5 kpm baseline → 1.5 * 30*1440 = 64800 keys total → 2160 per day
            try store.writeBuckets([(d, 2160)])
        }
        settings.nudgeFloor = 0.5
        let metrics = try engine.computeMetrics()
        XCTAssertGreaterThan(metrics.effectiveBaseline, 0.5)
        XCTAssertEqual(metrics.effectiveBaseline, metrics.thirtyDayAverageKpm, accuracy: 1e-6)
    }

    func testFloorCanBeClearedByUser() {
        settings.nudgeFloor = 75
        XCTAssertEqual(settings.nudgeFloor, 75)
        settings.clearNudgeFloor()
        XCTAssertNil(settings.nudgeFloor)
    }
}
