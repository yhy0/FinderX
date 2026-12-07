import Foundation

/// Thread-safe monotonic index counter shared by multi-threaded directory & app scanners.
final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int

    init(initialValue: Int = 0) {
        self.value = initialValue
    }

    func next() -> Int {
        lock.lock()
        let current = value
        value += 1
        lock.unlock()
        return current
    }
}
