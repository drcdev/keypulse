# KeyPulse Security & Privacy Review

**Reviewer:** Independent audit at time of v1.0 implementation
**Scope:** Entire KeyPulse codebase, entitlements, dependencies
**Result:** All checks PASS

Every finding below was verified by direct inspection of source, the entitlements
file, and the Swift Package manifest.

---

## 1. Input capture safety

### 1.1 The tap callback reads no event field beyond `CGEventType`

**Finding:** The callback at `KeyPulse/Capture/EventTapManager.swift:124-147` performs
exactly two operations:

1. Handles `tapDisabledByTimeout` / `tapDisabledByUserInput` by re-enabling the tap.
2. Increments an atomic counter.

It never inspects `keyCode`, `keyboardType`, `flags`, `unicodeString`, source PID,
event timestamp, target process, or any other CGEvent field. A repo-wide grep for
`keyCode|keyboardType|CGEventGetIntegerValueField|CGEventGetFlags` finds only two
matches, both inside comments documenting the prohibition (see `EventTapManager.swift:7`
and `:144`). No call to `CGEventGetIntegerValueField`, `CGEventKeyboardGetUnicodeString`,
or `CGEventGetFlags` appears anywhere in the codebase.

**Status:** PASS.

### 1.2 The tap is listen-only

**Finding:** `CGEvent.tapCreate` is invoked with `options: .listenOnly`
(`EventTapManager.swift:103`). This means KeyPulse is forbidden by the OS from
modifying or dropping events; it can only observe their occurrence. The event is
returned unchanged via `Unmanaged.passUnretained(event)` on every code path
through the callback.

**Status:** PASS.

### 1.3 No debug-only or logged event data

**Finding:** No `print`, `NSLog`, `os_log`, or `Logger` call references any event
parameter. The only logging in the entire app is a single `NSLog` for database
failures in `KeyPulseApp.swift:35` and `:103` — neither references any keystroke
data. No `#if DEBUG` branch exists that relaxes any privacy guarantee.

**Status:** PASS.

---

## 2. Data storage safety

### 2.1 Schema contains no key-content columns

**Finding:** The single SQLite table `minute_buckets` is created in
`DatabaseManager.swift:62-68` with exactly three columns:

| Column | Type | Purpose |
|---|---|---|
| `id` | INTEGER PRIMARY KEY AUTOINCREMENT | Row identity |
| `timestamp` | INTEGER NOT NULL UNIQUE | Unix epoch seconds (minute-aligned) |
| `count` | INTEGER NOT NULL | Number of keystrokes in that minute |

No column stores key codes, modifier flags, application bundle IDs, window
titles, URLs, file paths, user names, hostnames, or any other identifiable
information. The schema is locked by GRDB's migration registry — the only
migration is `createMinuteBuckets`.

**Status:** PASS.

### 2.2 No query exposes raw event data

**Finding:** Every read path in `DatabaseManager.swift` operates on the three
columns above. `buckets(from:to:)` returns a typed `[MinuteBucket]` array where
`MinuteBucket` (defined in `Storage/MinuteBucket.swift`) has the same three
fields. No raw `Row` is ever exposed outside the database module.

**Status:** PASS.

### 2.3 Database path is within the user's app container

**Finding:** `DatabaseManager.defaultURL()` constructs the path at
`~/Library/Application Support/KeyPulse/keypulse.db`. The app is sandboxed, so
this resolves to the per-app container at
`~/Library/Containers/com.keypulse.KeyPulse/Data/Library/Application Support/KeyPulse/`.
No other process can read the file without explicit user permission via Finder
or `tccutil`.

**Status:** PASS.

---

## 3. Network isolation

### 3.1 No network entitlement

**Finding:** `KeyPulse/Resources/KeyPulse.entitlements` contains only:

```xml
com.apple.security.app-sandbox = true
```

Neither `com.apple.security.network.client` nor
`com.apple.security.network.server` is present. The sandbox profile blocks every
outbound and inbound socket the app could attempt.

**Status:** PASS.

### 3.2 No networking code anywhere

**Finding:** A repo-wide grep for `URLSession`, `URLRequest`, `NSURLConnection`,
`CFStreamCreate`, `Network.NWConnection`, `getaddrinfo`, `socket(`, `connect(`,
`send(`, or `recv(` returns zero matches in KeyPulse source. The only imports
used are `Foundation`, `Combine`, `CoreGraphics`, `ApplicationServices`, `os`,
`GRDB`, `AppKit`, and `SwiftUI` — none transitively exercised in a way that
performs network I/O in this codebase.

**Status:** PASS.

### 3.3 GRDB used in offline mode only

**Finding:** GRDB is opened with `DatabaseQueue(path:)` against a local file
(`DatabaseManager.swift:41`). No GRDB feature that involves cross-process or
remote access (replication, the Cloud Schema package, `DatabasePool` with custom
schedulers reaching out) is configured or imported. GRDB itself contains no
networking code — it is a SQLite wrapper.

**Status:** PASS.

---

## 4. Dependency review

### 4.1 Inventory

| Package | Version | URL | Network capability? |
|---|---|---|---|
| GRDB.swift | 6.29.3 (exact pin) | https://github.com/groue/GRDB.swift | No — pure SQLite wrapper |

This is the only third-party dependency. It is pinned to an exact version in
both `Package.swift` (`exact: "6.29.3"`) and `project.yml`
(`exactVersion: 6.29.3`). The `Package.resolved` file (generated on first build)
captures the exact commit hash for reproducibility.

### 4.2 Audit

- GRDB is widely audited, source-available, no telemetry, no networking. It
  links against the system SQLite library only.
- No version range, branch reference, or unversioned URL is used.

**Status:** PASS.

---

## 5. UserDefaults safety

### 5.1 Settings only — no behavioural data

**Finding:** `AppSettings.swift` defines the complete UserDefaults schema. The
keys are:

| Key | Value type | Sensitivity |
|---|---|---|
| `approachingThreshold` | Double | Configuration |
| `overThreshold` | Double | Configuration |
| `nudgeFloor` | Double or absent | Configuration |
| `snoozeDurationMinutes` | Int | Configuration |
| `workingHoursStartMinutes` | Int | Configuration |
| `workingHoursEndMinutes` | Int | Configuration |
| `dataRetentionDays` | Int | Configuration |
| `soundEnabled` | Bool | Configuration |
| `hudOriginX`, `hudOriginY` | Double | UI window position |

No keystroke counts, no current rates, no derived behavioural metrics, no
timestamps from event captures are stored in UserDefaults.

**Status:** PASS.

### 5.2 Namespacing

**Finding:** Every key is prefixed with `com.keypulse.` (`AppSettings.swift:8`).
No collision with system or other-app keys is possible.

**Status:** PASS.

---

## 6. Entitlements audit

### 6.1 Inventory

`KeyPulse/Resources/KeyPulse.entitlements`:

```xml
com.apple.security.app-sandbox = true
```

That is the entire entitlements file.

### 6.2 Privilege check

| Entitlement | Present | Justification |
|---|---|---|
| App sandbox | YES | Required for distribution; restricts all I/O. |
| Network client | NO | Not needed; intentionally omitted. |
| Network server | NO | Not needed; intentionally omitted. |
| User-selected files | NO | App writes only to its own container. |
| Accessibility (TCC) | Granted per-launch by the user via System Settings, not via an entitlement. The standard prompt flow surfaces `NSAccessibilityUsageDescription`. |

No entitlement exceeds the minimum needed to run the app.

**Status:** PASS.

---

## 7. Additional checks

### 7.1 Sandbox state at runtime

**Finding:** `ENABLE_APP_SANDBOX = YES` and `ENABLE_HARDENED_RUNTIME = YES` are
set in the Xcode project (`project.yml`). Both are independently verifiable in
the built `.app` via `codesign --display --entitlements -`.

**Status:** PASS.

### 7.2 No hardcoded paths outside the sandbox

**Finding:** The only filesystem path constructed is via
`FileManager.url(for: .applicationSupportDirectory, …)` which resolves inside
the sandbox container.

**Status:** PASS.

### 7.3 No secrets, API keys, or tokens

**Finding:** Repo scan finds no credentials, keys, tokens, or `.env` content.
The codebase contains nothing that needs to be redacted before publication.

**Status:** PASS.

### 7.4 Data flushed on shutdown

**Finding:** `applicationWillTerminate` calls `eventTapManager.flush()` so the
partial-minute counter is committed to disk before exit. The in-memory counter
is not persisted in any other form — at no point does it leave the process and
travel outside the on-disk minute bucket.

**Status:** PASS — note: this is a privacy *guarantee* (no shadow log of the
in-memory counter exists) as much as a feature.

### 7.5 No event-loop side channels

**Finding:** No event passes through a logging, telemetry, crash-reporting, or
analytics framework. The codebase imports none of: Sentry, Crashlytics,
Firebase, Mixpanel, Segment, or any equivalent.

**Status:** PASS.

---

## Summary

| Area | Result |
|---|---|
| Input capture safety | PASS |
| Data storage safety | PASS |
| Network isolation | PASS |
| Dependency review | PASS |
| UserDefaults safety | PASS |
| Entitlements audit | PASS |
| Additional checks | PASS |

KeyPulse meets every privacy commitment in the PRD. The implementation is
suitable for open-source publication; the documented guarantees can be
re-verified by any third party in under an hour using the steps above.
