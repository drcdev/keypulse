import XCTest
import GRDB

#if canImport(KeyPulseCore)
@testable import KeyPulseCore
#else
@testable import KeyPulse
#endif

/// One-shot probe that emits EXPLAIN QUERY PLAN output for each baseline query so the
/// performance review can verify the timestamp index is used.
final class ExplainPlanProbe: XCTestCase {

    func testExplainQueryPlans() throws {
        // Opt-in only — runs are slow because they populate 90 days of buckets.
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KEYPULSE_RUN_BENCHMARKS"] != nil,
                          "Set KEYPULSE_RUN_BENCHMARKS=1 to capture EXPLAIN QUERY PLAN output.")
        let store = try DatabaseManager.makeInMemory()
        // Populate so the planner has stats to optimize against
        for minute in 1...129_600 {
            try store.insertBucket(timestamp: Int64(minute * 60), count: 1)
        }
        let now = Int64(129_600 * 60)
        let queries: [(String, String)] = [
            ("5-min sum", "SELECT COALESCE(SUM(count), 0) FROM minute_buckets WHERE timestamp >= \(now - 300) AND timestamp < \(now)"),
            ("15-min sum", "SELECT COALESCE(SUM(count), 0) FROM minute_buckets WHERE timestamp >= \(now - 900) AND timestamp < \(now)"),
            ("1-hour sum", "SELECT COALESCE(SUM(count), 0) FROM minute_buckets WHERE timestamp >= \(now - 3600) AND timestamp < \(now)"),
            ("30-day sum", "SELECT COALESCE(SUM(count), 0) FROM minute_buckets WHERE timestamp >= \(now - 30*86400) AND timestamp < \(now)"),
            ("today sum", "SELECT COALESCE(SUM(count), 0) FROM minute_buckets WHERE timestamp >= \(now - 86400) AND timestamp < \(now)"),
            ("this week sum", "SELECT COALESCE(SUM(count), 0) FROM minute_buckets WHERE timestamp >= \(now - 7*86400) AND timestamp < \(now)"),
            ("distinct days", "SELECT DISTINCT (timestamp / 86400) * 86400 FROM minute_buckets WHERE timestamp >= \(now - 17*86400) AND timestamp < \(now)")
        ]
        let dbQueue = Mirror(reflecting: store).descendant("dbQueue") as! DatabaseQueue
        try dbQueue.read { db in
            for (label, sql) in queries {
                print("EXPLAIN QUERY PLAN for \(label):")
                let rows = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(sql)")
                for row in rows {
                    print("  \(row)")
                }
            }
        }
    }
}
