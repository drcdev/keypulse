# KeyPulse

A lightweight macOS menu bar app that monitors keystroke rate and nudges you
toward dictation when you're typing too much.

**KeyPulse counts only.** It never reads, stores, or transmits the content of
any keystroke. There is no network code, no analytics, no cloud sync, and no
third-party tracking. All data lives in a single local SQLite file inside the
app's sandbox container.

See [`SECURITY_REVIEW.md`](SECURITY_REVIEW.md) and
[`PERFORMANCE_REVIEW.md`](PERFORMANCE_REVIEW.md) for the privacy and
performance audits, and [`keypulse-prd.md`](keypulse-prd.md) for the product
spec.

---

## Requirements

- macOS 14 Sonoma or later (Apple Silicon recommended)
- Xcode 15 or later
- Accessibility permission for input monitoring (requested on first launch)

---

## Build

### Quick path — via XcodeGen

```sh
brew install xcodegen
xcodegen
open KeyPulse.xcodeproj
```

Build and run the `KeyPulse` scheme in Xcode. On first launch, macOS prompts
for Accessibility permission. Grant it in **System Settings → Privacy &
Security → Accessibility**, then quit and relaunch.

### Without Xcode — Swift Package Manager

The `KeyPulseCore` SPM target builds and tests the engine, storage, capture,
and settings layers. The full app target (with AppKit/SwiftUI UI) requires
Xcode.

```sh
swift build
swift test
```

### Tests

The test suite is fast and deterministic — all time-sensitive tests use an
injected `TestClock`, never `sleep()`.

```sh
swift test
# All 57 correctness tests pass in ~0.5 seconds.
```

Performance benchmarks and EXPLAIN QUERY PLAN probes are opt-in:

```sh
KEYPULSE_RUN_BENCHMARKS=1 swift test -c release --filter PerformanceBenchmarks
KEYPULSE_RUN_BENCHMARKS=1 swift test --filter ExplainPlanProbe
```

---

## How it works

```
CGEventTap (.keyDown, listenOnly)  →  atomic counter (60s window)  →
SQLite minute_buckets table  →  rate engine (5/15/60-min + 30-day baseline)
→  alert state machine (calibrating / normal / approaching / over / snoozed)
→  menu bar + floating HUD
```

- **Capture (`KeyPulse/Capture/`)**: A `CGEventTap` runs on a dedicated
  background thread. The callback never inspects any event field beyond its
  type; it just increments a counter and returns the event unchanged.
- **Storage (`KeyPulse/Storage/`)**: GRDB-managed SQLite at
  `~/Library/Application Support/KeyPulse/keypulse.db` with a single table
  (`minute_buckets`: id, timestamp, count). Indexed on timestamp. Pruned on
  every launch per the configured retention.
- **Engine (`KeyPulse/Engine/`)**: Every 30 seconds, the rate engine queries
  the database for windowed sums and computes the rate, baselines, and
  calibration status. The state machine evaluates the result and transitions
  between calibrating / normal / approaching / overThreshold / snoozed with
  a 2-minute anti-flap window.
- **UI (`KeyPulse/UI/`)**: An `NSStatusItem` icon tinted by state, a SwiftUI
  popover with the comparison table and sparkline, and a floating draggable
  `NSPanel` HUD with two visual states.
- **Settings (`KeyPulse/Settings/`)**: Thresholds, working hours, snooze
  duration, nudge floor, and data retention persisted in `UserDefaults`.

---

## Permissions

KeyPulse requires **Accessibility** (input monitoring). It does **not**
request:

- Network access (no client / server entitlement)
- Camera or microphone
- Calendar, contacts, photos, or any other TCC-protected resource
- Files outside its sandbox container

To grant Accessibility:

1. Launch KeyPulse.
2. The system prompt appears. Click **Open System Settings**.
3. Toggle KeyPulse to ON under **Privacy & Security → Accessibility**.
4. Relaunch KeyPulse.

To revoke at any time: toggle KeyPulse OFF in the same panel. KeyPulse will
detect the change and stop counting; no data leaves the database.

---

## Configuration

All settings live in the popover's **Settings…** button. Defaults:

| Setting | Default |
|---|---|
| Approaching threshold | 80% of effective baseline |
| Over threshold | 100% of effective baseline |
| Nudge floor | Unset |
| Snooze duration | 30 minutes |
| Working hours | 08:00 – 18:00 |
| Data retention | 90 days |
| Sound | Enabled |

The **nudge floor** is the most useful knob if you have light or seasonal
typing patterns. With the floor unset, the 30-day rolling average is used
directly — which can be very low if you only type a few hours per day,
making the threshold trigger easily. Set a floor (e.g. `200 kpm`) to enforce
a minimum below which nudges are suppressed.

---

## Privacy guarantees in one paragraph

The only thing KeyPulse persists about your typing is a count per minute. No
key codes, no application names, no window titles, no URLs, no timestamps
finer than a minute. The database is a single file inside the app's sandbox
container. There is no network code anywhere in the codebase. The
entitlements file contains exactly one entitlement: `app-sandbox`. The full
audit is in [`SECURITY_REVIEW.md`](SECURITY_REVIEW.md), and the codebase is
small enough to read top-to-bottom in under an hour.

---

## License

KeyPulse is intended for personal use and open-source publication. License
TBD — see the repository for the chosen terms.
