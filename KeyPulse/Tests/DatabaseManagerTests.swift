import XCTest

#if canImport(KeyPulseCore)
@testable import KeyPulseCore
#else
@testable import KeyPulse
#endif

final class DatabaseManagerTests: XCTestCase {

    private var store: DatabaseManager!

    override func setUp() {
        super.setUp()
        store = try! DatabaseManager.makeInMemory()
    }

    override func tearDown() {
        store = nil
        super.tearDown()
    }

    func testSchemaCreatedOnFirstLaunch() throws {
        // Insert succeeds — implies table exists post-migration
        try store.insertBucket(timestamp: 1_700_000_000, count: 5)
        let buckets = try store.buckets(from: 0, to: .max)
        XCTAssertEqual(buckets.count, 1)
    }

    func testWriteAndReadMinuteBucket() throws {
        try store.insertBucket(timestamp: 1_700_000_000, count: 42)
        let buckets = try store.buckets(from: 1_700_000_000, to: 1_700_000_060)
        XCTAssertEqual(buckets.count, 1)
        XCTAssertEqual(buckets[0].count, 42)
        XCTAssertEqual(buckets[0].timestamp, 1_700_000_000)
    }

    func testPruneDeletesOldRecords() throws {
        try store.insertBucket(timestamp: 1_000, count: 1)
        try store.insertBucket(timestamp: 2_000, count: 2)
        try store.insertBucket(timestamp: 3_000, count: 3)
        try store.pruneOldRecords(olderThan: 2_500)
        let remaining = try store.buckets(from: 0, to: .max)
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining[0].timestamp, 3_000)
    }

    func testPrunePreservesRecentRecords() throws {
        try store.insertBucket(timestamp: 5_000, count: 1)
        try store.pruneOldRecords(olderThan: 4_999)
        let remaining = try store.buckets(from: 0, to: .max)
        XCTAssertEqual(remaining.count, 1)
    }

    func testQueryReturnsCorrectRangeOfBuckets() throws {
        for ts in stride(from: Int64(1_000), through: Int64(10_000), by: 1_000) {
            try store.insertBucket(timestamp: ts, count: Int64(ts))
        }
        let buckets = try store.buckets(from: 3_000, to: 7_001)
        let timestamps = buckets.map(\.timestamp)
        XCTAssertEqual(timestamps, [3_000, 4_000, 5_000, 6_000, 7_000])
    }

    func testDuplicateTimestampHandling() throws {
        // Direct insertBucket should fail on duplicate timestamp (UNIQUE constraint)
        try store.insertBucket(timestamp: 1_700_000_000, count: 10)
        XCTAssertThrowsError(try store.insertBucket(timestamp: 1_700_000_000, count: 20))

        // addToBucket should aggregate counts safely
        try store.addToBucket(timestamp: 1_700_000_000, count: 5)
        let buckets = try store.buckets(from: 0, to: .max)
        XCTAssertEqual(buckets.count, 1)
        XCTAssertEqual(buckets[0].count, 15)
    }

    func testSumBucketsAggregatesInRange() throws {
        try store.insertBucket(timestamp: 100, count: 1)
        try store.insertBucket(timestamp: 200, count: 2)
        try store.insertBucket(timestamp: 300, count: 3)
        let sum = try store.sumBuckets(from: 100, to: 300)
        XCTAssertEqual(sum, 3)  // includes 100, 200 but excludes 300 (half-open)
    }

    func testMostRecentBucketTimestamp() throws {
        XCTAssertNil(try store.mostRecentBucketTimestamp())
        try store.insertBucket(timestamp: 100, count: 1)
        try store.insertBucket(timestamp: 500, count: 1)
        try store.insertBucket(timestamp: 200, count: 1)
        XCTAssertEqual(try store.mostRecentBucketTimestamp(), 500)
    }
}
