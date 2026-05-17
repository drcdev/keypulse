import Foundation
import Combine

enum AlertState: String, Equatable {
    case calibrating
    case normal
    case approaching
    case overThreshold
    case snoozed
}

protocol AlertSoundPlaying: AnyObject {
    func playApproachingSound()
    func playOverThresholdSound()
}

final class AlertStateMachine: ObservableObject {
    @Published private(set) var state: AlertState = .calibrating

    private let settings: AppSettings
    private let clock: Clock
    private let calendar: Calendar
    private weak var soundPlayer: AlertSoundPlaying?

    /// Number of consecutive evaluation cycles where current rate has been below the
    /// approaching threshold. Used to gate the transition back to `.normal`.
    private var consecutiveBelowApproachingCycles: Int = 0

    /// When set, all alerts are suppressed until this instant.
    private var snoozeUntil: Date?

    /// Tracks whether we've already played each sound for the current escalation cycle.
    /// Reset when state returns to `.normal`.
    private var playedApproachingSound = false
    private var playedOverThresholdSound = false

    /// Two consecutive evaluation cycles of 30 seconds = 60 seconds. PRD specifies the
    /// anti-flap window as 2 minutes, achieved by requiring the rate to remain below
    /// 80% across this many consecutive cycles.
    static let antiFlapCyclesRequired = 4

    init(settings: AppSettings,
         clock: Clock = SystemClock(),
         calendar: Calendar = .current,
         soundPlayer: AlertSoundPlaying? = nil) {
        self.settings = settings
        self.clock = clock
        self.calendar = calendar
        self.soundPlayer = soundPlayer
    }

    func attachSoundPlayer(_ player: AlertSoundPlaying) {
        self.soundPlayer = player
    }

    /// Activate snooze for the configured duration.
    func snooze() {
        let minutes = settings.snoozeDurationMinutes
        snoozeUntil = clock.now().addingTimeInterval(TimeInterval(minutes * 60))
        transition(to: .snoozed)
    }

    /// Evaluate the next state based on current metrics. Called every 30 seconds by the
    /// owner; safe to invoke from tests directly.
    func evaluate(metrics: RateMetrics) {
        // 1) Calibrating overrides everything.
        if metrics.isCalibrating {
            transition(to: .calibrating, suppressSound: true)
            return
        }

        // 2) Snooze active?
        if let until = snoozeUntil, clock.now() < until {
            // Stay snoozed; don't escalate, don't play sound.
            if state != .snoozed { transition(to: .snoozed, suppressSound: true) }
            return
        } else if snoozeUntil != nil {
            snoozeUntil = nil
        }

        // 3) Outside working hours suppresses alerts. Treat as normal regardless of rate.
        if !isWithinWorkingHours(clock.now()) {
            transition(to: .normal, suppressSound: true)
            consecutiveBelowApproachingCycles = 0
            return
        }

        let approaching = settings.approachingThreshold
        let over = settings.overThreshold
        let baseline = metrics.effectiveBaseline

        // If we have no baseline yet, treat as normal to avoid divide-by-zero noise.
        guard baseline > 0 else {
            transition(to: .normal, suppressSound: true)
            return
        }

        let ratio = metrics.deviationScore

        if ratio >= over {
            consecutiveBelowApproachingCycles = 0
            transition(to: .overThreshold)
        } else if ratio >= approaching {
            consecutiveBelowApproachingCycles = 0
            transition(to: .approaching)
        } else {
            // Below approaching threshold.
            if state == .approaching || state == .overThreshold {
                consecutiveBelowApproachingCycles += 1
                if consecutiveBelowApproachingCycles >= Self.antiFlapCyclesRequired {
                    transition(to: .normal, suppressSound: true)
                }
                // Otherwise: keep current elevated state until anti-flap window passes.
            } else {
                transition(to: .normal, suppressSound: true)
            }
        }
    }

    // MARK: - Transition

    private func transition(to newState: AlertState, suppressSound: Bool = false) {
        let previous = state
        guard newState != previous else { return }
        state = newState

        if newState == .normal || newState == .calibrating {
            playedApproachingSound = false
            playedOverThresholdSound = false
            consecutiveBelowApproachingCycles = 0
        }

        guard !suppressSound, settings.soundEnabled else { return }

        switch newState {
        case .approaching:
            if !playedApproachingSound {
                playedApproachingSound = true
                soundPlayer?.playApproachingSound()
            }
        case .overThreshold:
            if !playedOverThresholdSound {
                playedOverThresholdSound = true
                soundPlayer?.playOverThresholdSound()
            }
        default:
            break
        }
    }

    // MARK: - Working hours

    private func isWithinWorkingHours(_ date: Date) -> Bool {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let minutesSinceMidnight = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        let start = settings.workingHoursStartMinutes
        let end = settings.workingHoursEndMinutes
        if start <= end {
            return minutesSinceMidnight >= start && minutesSinceMidnight < end
        } else {
            // Overnight working hours (e.g. start 22:00, end 06:00) — unusual but supported.
            return minutesSinceMidnight >= start || minutesSinceMidnight < end
        }
    }
}
