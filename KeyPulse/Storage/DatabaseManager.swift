import Foundation
import GRDB

protocol BucketStorage: AnyObject {
    func insertBucket(timestamp: Int64, count: Int64) throws
    func addToBucket(timestamp: Int64, count: Int64) throws
    func buckets(from startTimestamp: Int64, to endTimestamp: Int64) throws -> [MinuteBucket]
    func sumBuckets(from startTimestamp: Int64, to endTimestamp: Int64) throws -> Int64
    func mostRecentBucketTimestamp() throws -> Int64?
    func distinctDays(from startTimestamp: Int64, to endTimestamp: Int64, calendar: Calendar) throws -> [Date]
    func pruneOldRecords(olderThan cutoffTimestamp: Int64) throws
    func deleteAll() throws
}

final class DatabaseManager: BucketStorage {
    private let dbQueue: DatabaseQueue

    init(dbQueue: DatabaseQueue) throws {
        self.dbQueue = dbQueue
        try migrate()
    }

    /// Opens the on-disk database at the standard Application Support location.
    static func defaultURL() throws -> URL {
        let fm = FileManager.default
        let appSupport = try fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = appSupport.appendingPathComponent("KeyPulse", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent("keypulse.db")
    }

    static func makeOnDisk() throws -> DatabaseManager {
        let url = try defaultURL()
        var config = Configuration()
        config.foreignKeysEnabled = true
        let queue = try DatabaseQueue(path: url.path, configuration: config)
        return try DatabaseManager(dbQueue: queue)
    }

    static func makeInMemory() throws -> DatabaseManager {
        let queue = try DatabaseQueue()
        return try DatabaseManager(dbQueue: queue)
    }

    private func migrate() throws {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("createMinuteBuckets") { db in
            try db.create(table: MinuteBucket.databaseTableName) { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("timestamp", .integer).notNull().unique()
                t.column("count", .integer).notNull()
            }
            try db.create(index: "idx_timestamp", on: MinuteBucket.databaseTableName, columns: ["timestamp"])
        }
        try migrator.migrate(dbQueue)
    }

    // MARK: - BucketStorage

    func insertBucket(timestamp: Int64, count: Int64) throws {
        try dbQueue.write { db in
            var bucket = MinuteBucket(id: nil, timestamp: timestamp, count: count)
            try bucket.insert(db)
        }
    }

    /// Upserts a minute bucket — if a row exists for the same minute, adds to the count.
    /// Used by the flush path so multiple flushes in the same wall-clock minute aggregate safely.
    func addToBucket(timestamp: Int64, count: Int64) throws {
        try dbQueue.write { db in
            if let existing = try MinuteBucket
                .filter(MinuteBucket.Columns.timestamp == timestamp)
                .fetchOne(db) {
                let newCount = existing.count + count
                try MinuteBucket
                    .filter(MinuteBucket.Columns.timestamp == timestamp)
                    .updateAll(db, MinuteBucket.Columns.count.set(to: newCount))
            } else {
                var bucket = MinuteBucket(id: nil, timestamp: timestamp, count: count)
                try bucket.insert(db)
            }
        }
    }

    func buckets(from startTimestamp: Int64, to endTimestamp: Int64) throws -> [MinuteBucket] {
        try dbQueue.read { db in
            try MinuteBucket
                .filter(MinuteBucket.Columns.timestamp >= startTimestamp)
                .filter(MinuteBucket.Columns.timestamp < endTimestamp)
                .order(MinuteBucket.Columns.timestamp.asc)
                .fetchAll(db)
        }
    }

    func sumBuckets(from startTimestamp: Int64, to endTimestamp: Int64) throws -> Int64 {
        try dbQueue.read { db in
            let sql = "SELECT COALESCE(SUM(count), 0) FROM minute_buckets WHERE timestamp >= ? AND timestamp < ?"
            return try Int64.fetchOne(db, sql: sql, arguments: [startTimestamp, endTimestamp]) ?? 0
        }
    }

    func mostRecentBucketTimestamp() throws -> Int64? {
        try dbQueue.read { db in
            try Int64.fetchOne(db, sql: "SELECT MAX(timestamp) FROM minute_buckets")
        }
    }

    func distinctDays(from startTimestamp: Int64, to endTimestamp: Int64, calendar: Calendar) throws -> [Date] {
        // SQL projects each bucket to its UTC-day-aligned timestamp and returns the
        // distinct set. At most ~60 rows per call vs. 86,400+ for a full bucket scan.
        let sql = """
            SELECT DISTINCT (timestamp / 86400) * 86400 AS day_ts
            FROM minute_buckets
            WHERE timestamp >= ? AND timestamp < ?
            ORDER BY day_ts
        """
        let utcDayStarts = try dbQueue.read { db in
            try Int64.fetchAll(db, sql: sql, arguments: [startTimestamp, endTimestamp])
        }
        // Collapse UTC-day starts to the user's calendar startOfDay so DST and non-UTC
        // timezones group correctly.
        var localDays = Set<Date>()
        for seconds in utcDayStarts {
            let date = Date(timeIntervalSince1970: TimeInterval(seconds))
            localDays.insert(calendar.startOfDay(for: date))
        }
        return localDays.sorted()
    }

    func pruneOldRecords(olderThan cutoffTimestamp: Int64) throws {
        try dbQueue.write { db in
            try db.execute(
                sql: "DELETE FROM minute_buckets WHERE timestamp < ?",
                arguments: [cutoffTimestamp]
            )
        }
    }

    func deleteAll() throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM minute_buckets")
        }
    }
}
