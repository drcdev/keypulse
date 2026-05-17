import XCTest

#if canImport(KeyPulseCore)
@testable import KeyPulseCore
#else
@testable import KeyPulse
#endif

/// One-shot performance benchmarks that populate the database with 90 days of buckets
/// (129,600 rows) and time core operations. These are intentionally separate from the
/// correctness suite so they don't gate CI. Run with:
///
///     swift test --filter PerformanceBenchmarks
///
/// Numbers are recorded in PERFORMANCE_REVIEW.md.
final class PerformanceBenchmarks: XCTestCase {

    override func setUp() async throws {
        try await super.setUp()
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KEYPULSE_RUN_BENCHMARKS"] != nil,
                          "Set KEYPULSE_RUN_BENCHMARKS=1 to run perf benchmarks (slow).")
    }

    private func makePopulatedStore(daysOfData: Int) throws -> DatabaseManager {
        let store = try DatabaseManager.makeInMemory()
        // 90 days × 1440 buckets/day = 129,600 rows
        let now = referenceDate
        let totalMinutes = daysOfData * 24 * 60
        for minute in 1...totalMinutes {
            let ts = MinuteBucket.startOfMinute(now.addingTimeInterval(TimeInterval(-minute * 60)))
            try store.insertBucket(timestamp: ts, count: Int64.random(in: 0...400))
        }
        return store
    }

    func testCounterIncrementThroughput() {
        let store = try! DatabaseManager.makeInMemory()
        let tap = EventTapManager(store: store, clock: TestClock(referenceDate))
        let iterations = 1_000_000

        let start = DispatchTime.now()
        for _ in 0..<iterations {
            tap.incrementCounter()
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000_000
        let nsPerIncrement = (elapsed / Double(iterations)) * 1_000_000_000
        print("PERF counter increment: \(String(format: "%.2f", nsPerIncrement)) ns/op (\(iterations) iterations in \(String(format: "%.3f", elapsed))s)")
        XCTAssertLessThan(nsPerIncrement, 100_000, "Counter increment should stay under 0.1ms even on slow CI")
    }

    func testSingleBucketInsertLatency() {
        let store = try! DatabaseManager.makeInMemory()
        let iterations = 1000

        let start = DispatchTime.now()
        for i in 0..<iterations {
            try! store.insertBucket(timestamp: Int64(i * 60), count: 100)
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000_000
        let msPerInsert = (elapsed / Double(iterations)) * 1000
        print("PERF bucket insert: \(String(format: "%.3f", msPerInsert)) ms/insert (\(iterations) inserts)")
        XCTAssertLessThan(msPerInsert, 5.0)
    }

    func testRateEngineRefreshAgainst90DaysOfData() throws {
        let store = try makePopulatedStore(daysOfData: 90)
        let settings = AppSettings.ephemeral()
        let clock = TestClock(referenceDate)
        let engine = RateEngine(store: store, settings: settings, clock: clock, calendar: testCalendar)

        // Warm up
        _ = try engine.computeMetrics()

        let iterations = 50
        let start = DispatchTime.now()
        for _ in 0..<iterations {
            _ = try engine.computeMetrics()
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000_000
        let msPerRefresh = (elapsed / Double(iterations)) * 1000
        print("PERF rate engine refresh @90d/129,600 rows: \(String(format: "%.2f", msPerRefresh)) ms/refresh")
        // 50ms is the PRD release-mode target; allow CI/debug noise headroom.
        XCTAssertLessThan(msPerRefresh, 100.0)
    }

    func testPruneTimeWith90DaysOfData() throws {
        let store = try makePopulatedStore(daysOfData: 90)
        let cutoff = Int64(referenceDate.addingTimeInterval(-TimeInterval(60 * 24 * 60 * 60)).timeIntervalSince1970)
        let start = DispatchTime.now()
        try store.pruneOldRecords(olderThan: cutoff)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
        print("PERF prune 30 days of data: \(String(format: "%.1f", elapsed)) ms")
        XCTAssertLessThan(elapsed, 1000.0)
    }
}
