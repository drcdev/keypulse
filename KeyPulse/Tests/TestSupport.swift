import Foundation
import XCTest

#if canImport(KeyPulseCore)
@testable import KeyPulseCore
#else
@testable import KeyPulse
#endif

/// Deterministic injectable clock used by every time-sensitive test.
final class TestClock: Clock {
    private var currentTime: Date
    init(_ time: Date) { self.currentTime = time }
    func now() -> Date { currentTime }
    func advance(by interval: TimeInterval) { currentTime.addTimeInterval(interval) }
    func set(_ time: Date) { currentTime = time }
}

/// Stub sound player that records which sounds were played without making noise.
final class RecordingSoundPlayer: AlertSoundPlaying {
    private(set) var approachingPlays = 0
    private(set) var overThresholdPlays = 0
    func playApproachingSound() { approachingPlays += 1 }
    func playOverThresholdSound() { overThresholdPlays += 1 }
    func reset() { approachingPlays = 0; overThresholdPlays = 0 }
}

extension AppSettings {
    /// Build an isolated AppSettings backed by an in-memory UserDefaults suite so tests
    /// do not pollute the user's domain.
    static func ephemeral() -> AppSettings {
        let suiteName = "com.keypulse.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return AppSettings(defaults: defaults)
    }
}

/// Convenience for writing buckets directly during tests.
extension BucketStorage {
    func writeBuckets(_ pairs: [(Date, Int)], align: Bool = true) throws {
        for (date, count) in pairs {
            let ts = align ? MinuteBucket.startOfMinute(date) : Int64(date.timeIntervalSince1970)
            try addToBucket(timestamp: ts, count: Int64(count))
        }
    }
}

/// UTC calendar — used by every test so wall-clock arithmetic is deterministic across CI.
let testCalendar: Calendar = {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    cal.firstWeekday = 2  // Monday — stable across test environments
    return cal
}()

/// A fixed reference time used by most tests so we never depend on `Date()`.
let referenceDate: Date = {
    var components = DateComponents()
    components.year = 2026
    components.month = 3
    components.day = 15
    components.hour = 12
    components.minute = 0
    components.second = 0
    components.timeZone = TimeZone(identifier: "UTC")
    return testCalendar.date(from: components)!
}()
