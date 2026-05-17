import Foundation
import Combine

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private enum Key {
        static let prefix = "com.keypulse."
        static let approachingThreshold = prefix + "approachingThreshold"
        static let overThreshold = prefix + "overThreshold"
        static let nudgeFloor = prefix + "nudgeFloor"
        static let snoozeDurationMinutes = prefix + "snoozeDurationMinutes"
        static let workingHoursStartMinutes = prefix + "workingHoursStartMinutes"
        static let workingHoursEndMinutes = prefix + "workingHoursEndMinutes"
        static let dataRetentionDays = prefix + "dataRetentionDays"
        static let soundEnabled = prefix + "soundEnabled"
        static let hudOriginX = prefix + "hudOriginX"
        static let hudOriginY = prefix + "hudOriginY"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        registerDefaults()
        load()
    }

    // MARK: - Published state

    @Published var approachingThreshold: Double = 0.80 {
        didSet {
            let clamped = clampPercent(approachingThreshold)
            if clamped != approachingThreshold { approachingThreshold = clamped; return }
            if approachingThreshold >= overThreshold {
                overThreshold = min(2.0, approachingThreshold + 0.01)
            }
            defaults.set(approachingThreshold, forKey: Key.approachingThreshold)
        }
    }

    @Published var overThreshold: Double = 1.00 {
        didSet {
            let clamped = clampPercent(overThreshold)
            if clamped != overThreshold { overThreshold = clamped; return }
            if overThreshold <= approachingThreshold {
                approachingThreshold = max(0.0, overThreshold - 0.01)
            }
            defaults.set(overThreshold, forKey: Key.overThreshold)
        }
    }

    @Published var nudgeFloor: Double? = nil {
        didSet {
            if let value = nudgeFloor {
                defaults.set(max(0, value), forKey: Key.nudgeFloor)
            } else {
                defaults.removeObject(forKey: Key.nudgeFloor)
            }
        }
    }

    @Published var snoozeDurationMinutes: Int = 30 {
        didSet { defaults.set(snoozeDurationMinutes, forKey: Key.snoozeDurationMinutes) }
    }

    /// Minutes since midnight, 0-1439
    @Published var workingHoursStartMinutes: Int = 8 * 60 {
        didSet {
            if workingHoursStartMinutes >= workingHoursEndMinutes {
                workingHoursEndMinutes = min(24 * 60 - 1, workingHoursStartMinutes + 60)
            }
            defaults.set(workingHoursStartMinutes, forKey: Key.workingHoursStartMinutes)
        }
    }

    @Published var workingHoursEndMinutes: Int = 18 * 60 {
        didSet {
            if workingHoursEndMinutes <= workingHoursStartMinutes {
                workingHoursStartMinutes = max(0, workingHoursEndMinutes - 60)
            }
            defaults.set(workingHoursEndMinutes, forKey: Key.workingHoursEndMinutes)
        }
    }

    @Published var dataRetentionDays: Int = 90 {
        didSet { defaults.set(dataRetentionDays, forKey: Key.dataRetentionDays) }
    }

    @Published var soundEnabled: Bool = true {
        didSet { defaults.set(soundEnabled, forKey: Key.soundEnabled) }
    }

    // HUD frame origin persistence (CGPoint stored as two doubles)
    var hudOrigin: CGPoint? {
        get {
            guard defaults.object(forKey: Key.hudOriginX) != nil,
                  defaults.object(forKey: Key.hudOriginY) != nil else { return nil }
            return CGPoint(
                x: defaults.double(forKey: Key.hudOriginX),
                y: defaults.double(forKey: Key.hudOriginY)
            )
        }
        set {
            if let value = newValue {
                defaults.set(Double(value.x), forKey: Key.hudOriginX)
                defaults.set(Double(value.y), forKey: Key.hudOriginY)
            } else {
                defaults.removeObject(forKey: Key.hudOriginX)
                defaults.removeObject(forKey: Key.hudOriginY)
            }
        }
    }

    func clearNudgeFloor() { nudgeFloor = nil }

    private func registerDefaults() {
        defaults.register(defaults: [
            Key.approachingThreshold: 0.80,
            Key.overThreshold: 1.00,
            Key.snoozeDurationMinutes: 30,
            Key.workingHoursStartMinutes: 8 * 60,
            Key.workingHoursEndMinutes: 18 * 60,
            Key.dataRetentionDays: 90,
            Key.soundEnabled: true
        ])
    }

    private func load() {
        approachingThreshold = defaults.double(forKey: Key.approachingThreshold)
        overThreshold = defaults.double(forKey: Key.overThreshold)
        if defaults.object(forKey: Key.nudgeFloor) != nil {
            nudgeFloor = defaults.double(forKey: Key.nudgeFloor)
        } else {
            nudgeFloor = nil
        }
        snoozeDurationMinutes = defaults.integer(forKey: Key.snoozeDurationMinutes)
        workingHoursStartMinutes = defaults.integer(forKey: Key.workingHoursStartMinutes)
        workingHoursEndMinutes = defaults.integer(forKey: Key.workingHoursEndMinutes)
        dataRetentionDays = defaults.integer(forKey: Key.dataRetentionDays)
        soundEnabled = defaults.bool(forKey: Key.soundEnabled)
    }

    private func clampPercent(_ value: Double) -> Double {
        min(2.0, max(0.0, value))
    }
}
