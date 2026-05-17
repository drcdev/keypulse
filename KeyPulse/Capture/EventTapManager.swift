import Foundation
import CoreGraphics
import ApplicationServices
import os

/// Captures system-wide keyDown events via CGEventTap and aggregates a count-only
/// signal into 1-minute SQLite buckets. The tap callback NEVER reads keyCode,
/// modifiers, or any field of the event other than its CGEventType.
final class EventTapManager {

    /// Atomic-style counter protected by OSAllocatedUnfairLock. Lock-free in the common
    /// uncontended path; access in the callback is bounded to a single increment.
    private let counter = OSAllocatedUnfairLock<UInt64>(initialState: 0)

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapThread: Thread?
    private var tapRunLoop: CFRunLoop?

    private var flushTimer: DispatchSourceTimer?
    private let flushQueue = DispatchQueue(label: "com.keypulse.flush", qos: .utility)

    private let store: BucketStorage
    private let clock: Clock

    /// Posted when the tap is disabled by the OS (e.g. permission revoked or timeout).
    /// The owner may listen for this to surface a UI affordance.
    static let tapDisabledNotification = Notification.Name("com.keypulse.eventtap.disabled")

    init(store: BucketStorage, clock: Clock = SystemClock()) {
        self.store = store
        self.clock = clock
    }

    deinit {
        stop()
    }

    // MARK: - Lifecycle

    /// Returns true if the tap is enabled. Returns false if Accessibility permission is
    /// not granted or if tap creation otherwise failed.
    @discardableResult
    func start() -> Bool {
        guard tapThread == nil else { return true }
        var success = false
        let setupComplete = DispatchSemaphore(value: 0)

        let thread = Thread { [weak self] in
            guard let self = self else { return }
            self.tapRunLoop = CFRunLoopGetCurrent()
            success = self.installTap()
            setupComplete.signal()
            // Run the loop forever — the tap callback fires on this thread.
            CFRunLoopRun()
        }
        thread.name = "com.keypulse.eventtap"
        thread.qualityOfService = .userInteractive
        thread.start()
        tapThread = thread
        setupComplete.wait()

        if success {
            startFlushTimer()
        }
        return success
    }

    func stop() {
        flushTimer?.cancel()
        flushTimer = nil

        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource, let loop = tapRunLoop {
            CFRunLoopRemoveSource(loop, source, .commonModes)
        }
        if let loop = tapRunLoop {
            CFRunLoopStop(loop)
        }
        eventTap = nil
        runLoopSource = nil
        tapRunLoop = nil
        tapThread = nil
    }

    /// Returns true when the process has been granted Accessibility privileges. The
    /// `prompt` flag asks the system to surface its standard request dialog when needed.
    @discardableResult
    static func ensureAccessibilityPermission(prompt: Bool) -> Bool {
        let options: [String: Any] = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt
        ]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    // MARK: - Tap installation

    private func installTap() -> Bool {
        let mask: CGEventMask = 1 << CGEventType.keyDown.rawValue
        let opaqueSelf = Unmanaged.passUnretained(self).toOpaque()

        // .listenOnly is privileged-listening only — we cannot modify or drop events.
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: EventTapManager.tapCallback,
            userInfo: opaqueSelf
        ) else {
            return false
        }
        eventTap = tap

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        if let loop = tapRunLoop, let source = source {
            CFRunLoopAddSource(loop, source, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    // MARK: - Callback

    /// Static C-style callback. The body intentionally does only two things:
    /// (1) handle the OS disabling our tap by re-enabling it, and
    /// (2) increment a counter. No event data is inspected.
    private static let tapCallback: CGEventTapCallBack = { _, type, event, refcon in
        guard let refcon = refcon else { return Unmanaged.passUnretained(event) }
        let manager = Unmanaged<EventTapManager>.fromOpaque(refcon).takeUnretainedValue()

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = manager.eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            NotificationCenter.default.post(name: EventTapManager.tapDisabledNotification, object: nil)
            return Unmanaged.passUnretained(event)
        }

        // The only thing we read is `type` (already checked above). We do NOT touch
        // keyCode, keyboardType, flags, or any field of the event. Pass through unchanged.
        manager.incrementCounter()
        return Unmanaged.passUnretained(event)
    }

    @inline(__always)
    func incrementCounter() {
        counter.withLock { value in
            value &+= 1
        }
    }

    // MARK: - Flush

    private func startFlushTimer() {
        let timer = DispatchSource.makeTimerSource(queue: flushQueue)
        timer.schedule(deadline: .now() + 60, repeating: 60.0, leeway: .seconds(1))
        timer.setEventHandler { [weak self] in self?.flush() }
        timer.resume()
        flushTimer = timer
    }

    /// Atomically swaps the counter to zero and writes the previous value into the
    /// current minute bucket. Multiple flushes in the same minute aggregate.
    func flush() {
        let snapshot = counter.withLock { value -> UInt64 in
            let old = value
            value = 0
            return old
        }
        guard snapshot > 0 else { return }

        let now = clock.now()
        let bucketStart = MinuteBucket.startOfMinute(now)
        do {
            try store.addToBucket(timestamp: bucketStart, count: Int64(snapshot))
        } catch {
            // If write fails we drop the count rather than risk crashing or growing
            // memory unboundedly. Keystrokes themselves are not retained anywhere.
        }
    }
}
