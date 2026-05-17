import Foundation

protocol Clock: AnyObject {
    func now() -> Date
}

final class SystemClock: Clock {
    func now() -> Date { Date() }
}
