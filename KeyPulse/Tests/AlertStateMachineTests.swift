import XCTest

#if canImport(KeyPulseCore)
@testable import KeyPulseCore
#else
@testable import KeyPulse
#endif

final class AlertStateMachineTests: XCTestCase {

    private var settings: AppSettings!
    private var clock: TestClock!
    private var sound: RecordingSoundPlayer!
    private var machine: AlertStateMachine!

    override func setUp() {
        super.setUp()
        settings = AppSettings.ephemeral()
        // Force working hours to encompass our 12:00 reference time
        settings.workingHoursStartMinutes = 0
        settings.workingHoursEndMinutes = 24 * 60 - 1
        clock = TestClock(referenceDate)
        sound = RecordingSoundPlayer()
        machine = AlertStateMachine(settings: settings, clock: clock, calendar: testCalendar, soundPlayer: sound)
    }

    private func metrics(deviation: Double,
                         isCalibrating: Bool = false,
                         effectiveBaseline: Double = 100,
                         daysOfData: Int = 30) -> RateMetrics {
        var m = RateMetrics.zero
        m.effectiveBaseline = effectiveBaseline
        m.currentRate = deviation * effectiveBaseline
        m.deviationScore = deviation
        m.isCalibrating = isCalibrating
        m.daysOfDataAvailable = daysOfData
        m.lastUpdated = clock.now()
        return m
    }

    // MARK: - Calibration

    func testInitialStateIsCalibratingWhenNoData() {
        machine.evaluate(metrics: metrics(deviation: 0, isCalibrating: true, effectiveBaseline: 0, daysOfData: 0))
        XCTAssertEqual(machine.state, .calibrating)
    }

    func testCalibratingStateSupressesAllAlerts() {
        machine.evaluate(metrics: metrics(deviation: 2.0, isCalibrating: true, daysOfData: 1))
        XCTAssertEqual(machine.state, .calibrating)
        XCTAssertEqual(sound.approachingPlays, 0)
        XCTAssertEqual(sound.overThresholdPlays, 0)
    }

    // MARK: - Normal / approaching / over

    func testStaysNormalBelowApproachingThreshold() {
        machine.evaluate(metrics: metrics(deviation: 0.5))
        XCTAssertEqual(machine.state, .normal)
    }

    func testTransitionsToApproachingAt80Percent() {
        machine.evaluate(metrics: metrics(deviation: 0.85))
        XCTAssertEqual(machine.state, .approaching)
    }

    func testTransitionsToOverThresholdAt100Percent() {
        machine.evaluate(metrics: metrics(deviation: 1.0))
        XCTAssertEqual(machine.state, .overThreshold)
    }

    // MARK: - Anti-flap

    func testNoTransitionToNormalBeforeAntiFlapPeriod() {
        machine.evaluate(metrics: metrics(deviation: 1.1))
        XCTAssertEqual(machine.state, .overThreshold)
        // First cycle below 80% — must remain elevated
        machine.evaluate(metrics: metrics(deviation: 0.5))
        XCTAssertEqual(machine.state, .overThreshold)
        // Second cycle below — still elevated
        machine.evaluate(metrics: metrics(deviation: 0.5))
        XCTAssertEqual(machine.state, .overThreshold)
        // Third cycle below — still elevated
        machine.evaluate(metrics: metrics(deviation: 0.5))
        XCTAssertEqual(machine.state, .overThreshold)
    }

    func testTransitionsToNormalAfterTwoConsecutiveCyclesBelow80() {
        machine.evaluate(metrics: metrics(deviation: 1.1))
        for _ in 0..<AlertStateMachine.antiFlapCyclesRequired {
            machine.evaluate(metrics: metrics(deviation: 0.4))
        }
        XCTAssertEqual(machine.state, .normal)
    }

    // MARK: - Snooze

    func testSnoozeSupressesAlerts() {
        settings.snoozeDurationMinutes = 15
        machine.evaluate(metrics: metrics(deviation: 1.5))
        XCTAssertEqual(machine.state, .overThreshold)
        machine.snooze()
        XCTAssertEqual(machine.state, .snoozed)
        // Even at 200% the snooze must hold
        machine.evaluate(metrics: metrics(deviation: 2.0))
        XCTAssertEqual(machine.state, .snoozed)
    }

    func testSnoozeExpiresAndReEvaluates() {
        settings.snoozeDurationMinutes = 15
        machine.snooze()
        XCTAssertEqual(machine.state, .snoozed)
        clock.advance(by: 16 * 60)
        machine.evaluate(metrics: metrics(deviation: 1.5))
        XCTAssertEqual(machine.state, .overThreshold)
    }

    // MARK: - Working hours

    func testOutsideWorkingHoursSupressesAlerts() {
        // Working hours 09:00 - 17:00, clock is 12:00; set start/end so we're outside
        settings.workingHoursStartMinutes = 13 * 60
        settings.workingHoursEndMinutes = 18 * 60
        machine.evaluate(metrics: metrics(deviation: 1.5))
        XCTAssertEqual(machine.state, .normal)
        XCTAssertEqual(sound.overThresholdPlays, 0)
    }

    func testInsideWorkingHoursAllowsAlerts() {
        settings.workingHoursStartMinutes = 11 * 60
        settings.workingHoursEndMinutes = 13 * 60
        machine.evaluate(metrics: metrics(deviation: 1.5))
        XCTAssertEqual(machine.state, .overThreshold)
    }

    // MARK: - Sound

    func testSoundFiredOnceOnApproachingEntry() {
        machine.evaluate(metrics: metrics(deviation: 0.85))
        machine.evaluate(metrics: metrics(deviation: 0.90))
        machine.evaluate(metrics: metrics(deviation: 0.95))
        XCTAssertEqual(sound.approachingPlays, 1)
    }

    func testSoundFiredOnceOnOverThresholdEntry() {
        machine.evaluate(metrics: metrics(deviation: 1.1))
        machine.evaluate(metrics: metrics(deviation: 1.2))
        XCTAssertEqual(sound.overThresholdPlays, 1)
    }

    func testSoundNotRepeatWithoutStateReset() {
        machine.evaluate(metrics: metrics(deviation: 0.85))  // approaching - 1 sound
        machine.evaluate(metrics: metrics(deviation: 1.1))   // over - 1 sound
        machine.evaluate(metrics: metrics(deviation: 0.85))  // back to approaching — anti-flap keeps over
        XCTAssertEqual(sound.approachingPlays, 1)
        XCTAssertEqual(sound.overThresholdPlays, 1)
    }

    func testSoundsReplayAfterReturnToNormal() {
        machine.evaluate(metrics: metrics(deviation: 1.1))
        XCTAssertEqual(sound.overThresholdPlays, 1)
        // Anti-flap → normal
        for _ in 0..<AlertStateMachine.antiFlapCyclesRequired {
            machine.evaluate(metrics: metrics(deviation: 0.4))
        }
        XCTAssertEqual(machine.state, .normal)
        // Re-escalate — sound plays again
        machine.evaluate(metrics: metrics(deviation: 1.1))
        XCTAssertEqual(sound.overThresholdPlays, 2)
    }
}
