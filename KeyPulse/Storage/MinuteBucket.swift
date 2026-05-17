import Foundation
import GRDB

struct MinuteBucket: Codable, FetchableRecord, MutablePersistableRecord, Equatable {
    var id: Int64?
    var timestamp: Int64
    var count: Int64

    static let databaseTableName = "minute_buckets"

    enum Columns {
        static let id = Column("id")
        static let timestamp = Column("timestamp")
        static let count = Column("count")
    }

    var date: Date {
        Date(timeIntervalSince1970: TimeInterval(timestamp))
    }

    static func startOfMinute(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970.rounded(.down) / 60) * 60
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
