# PRD: KeyPulse — Keystroke Rate Monitor & Dictation Nudge

**Version:** 1.0  
**Owner:** Don Coleman  
**Status:** Approved  
**Last Updated:** 2026-05-16

---

## Problem Statement

Knowledge workers with RSI risk or voice-control goals have no lightweight, private tool that compares their current typing rate against their own baselines and actively nudges them toward lower-friction input like dictation. Existing tools track productivity broadly, require cloud access, or don't connect measurement to behaviour change.

---

## Goals

- Measure keystroke rate continuously and compare against rolling personal baselines
- Surface comparisons in a glanceable menu bar UI
- Nudge toward dictation at 80% of threshold (approaching), with persistent HUD and sound at 100%+
- Keep all data strictly local — no network, no key content, no identifying data

---

## Non-Goals

- Recording which keys are pressed
- Tracking application content or URLs
- Mouse or trackball metrics
- Cloud sync or multi-device support
- App-based nudge suppression rules
- Dictation detection (v2 candidate)
- Per-keyboard source tracking (v2 candidate)

---

## User Stories

| # | As Don, I want to… | So that… |
|---|---|---|
| US-1 | See my current rate vs my 15-min, 1-hr, daily, weekly, and 30-day averages | I understand where I am in context |
| US-2 | Get an ambient HUD warning as I approach my threshold | I reduce typing before I'm already over it |
| US-3 | Get a persistent HUD and chime when I cross my threshold | I'm clearly signalled to switch to dictation |
| US-4 | Snooze alerts for a set period | I'm not interrupted during legitimate high-typing bursts |
| US-5 | See a trend chart of my rate over the day and week | I can identify patterns and track long-term improvement |
| US-6 | Configure threshold percentages, floor rate, and working hours | The tool fits my actual workflow |
| US-7 | Trust that nothing leaves my machine | I have no privacy concern |
| US-8 | Have nudges withheld until a meaningful baseline exists | I'm not alerted against an unreliable reference |

---

## Functional Requirements

### F1 — Input Capture

- Use `CGEventTap` with `.keyDown` events to count keystrokes system-wide
- Count only — discard event content (keyCode, modifiers) immediately after incrementing counter
- Run capture on a dedicated background thread
- Aggregate keystroke counts into 1-minute buckets and write to SQLite every 60 seconds
- All connected keyboards treated as a single pool in v1

### F2 — Rate Calculation

- **Current rate:** keystrokes per minute computed over a rolling 5-minute window
- **Display baselines** (shown in UI for awareness; do not trigger nudges):
  - 15-minute rolling average
  - 1-hour rolling average
  - Daily average: today's total vs. 30-day daily mean
  - Weekly average: this week vs. prior 4-week average
- **Nudge baseline:** 30-day rolling average — slow-moving and self-calibrating
- **Effective baseline:** `MAX(30-day rolling average, nudge_floor)` where nudge_floor is user-configurable (see F8)
- **Deviation score:** `current_rate ÷ effective_baseline` — drives the alert state machine

### F3 — Alert States

| State | Trigger | Behaviour |
|---|---|---|
| Calibrating | < 3 days of data collected | Menu bar icon grey with calibration badge; all nudges suppressed |
| Normal | ≥ 3 days data AND current rate < 80% of effective baseline | Menu bar icon grey; no HUD |
| Approaching | Current rate 80–99% of effective baseline | Menu bar icon amber; small HUD appears; Tink system sound once |
| Over Threshold | Current rate ≥ 100% of effective baseline | Menu bar icon red; prominent HUD persists; Basso system sound once on crossing |
| Snoozed | User selects snooze action | All alerts suppressed for configured snooze duration |

State is evaluated every 30 seconds. Transitions back to Normal from Approaching or Over Threshold require the rate to fall below 80% for 2 consecutive minutes to prevent flapping.

### F4 — Floating HUD

- Implemented as `NSPanel` (non-activating, floating window level, always-on-top)
- Draggable; persists position between sessions via `UserDefaults`
- Default position: lower-right corner with safe margin from screen edge

**Approaching state:**
- Small, semi-transparent amber pill
- Displays current rate (kpm) and percentage of threshold (e.g. "312 kpm — 84% of threshold")

**Over Threshold state:**
- Larger, higher-opacity orange-to-red panel
- Displays current rate, percentage of threshold, and prompt "Consider switching to dictation"
- Snooze button with configured duration label

**Dismissal:**
- HUD auto-dismisses when rate falls below 80% of effective baseline for 2+ consecutive minutes
- User cannot manually close HUD while Over Threshold (must snooze or reduce rate)

### F5 — Menu Bar UI

- `NSStatusItem` with colour-coded icon: grey (Normal/Calibrating) / amber (Approaching) / red (Over Threshold)
- Calibrating state shows a small badge on the icon
- Click opens popover containing:
  - Current rate in keystrokes per minute
  - Comparison table: 15-min / 1-hr / daily / weekly / 30-day baseline with delta arrows and percentage
  - Calibration status banner when < 3 days of data: "Calibrating — X/3 days until nudges activate"
  - Sparkline chart of today's keystroke rate by hour
  - Snooze button (visible when Approaching or Over Threshold)
  - Settings button

### F6 — Settings

Accessible via popover Settings button. All settings persisted via `UserDefaults`.

| Setting | Default | Notes |
|---|---|---|
| Approaching threshold | 80% | Percentage of effective baseline triggering Approaching state |
| Over threshold | 100% | Percentage of effective baseline triggering Over Threshold state |
| Nudge floor rate | Unset | Minimum effective baseline in kpm; no floor enforced when unset |
| Snooze duration | 30 min | Options: 15 / 30 / 60 min |
| Working hours start | 08:00 | Nudges suppressed outside working hours |
| Working hours end | 18:00 | Nudges suppressed outside working hours |
| Data retention | 90 days | Records older than this pruned on launch |
| Sound enabled | On | Toggles all audio alerts |

### F7 — Baseline Cold Start and Calibration

**Progressive accumulation:**
- From day 1, all display baselines populate using all available history, however short
- Popover shows "Calibrating — X/3 days until nudges activate" during cold start window

**Nudge suppression during cold start:**
- All alert states (Approaching, Over Threshold), HUD, and sounds are fully suppressed until 3 full calendar days of data exist
- Menu bar icon remains grey with calibration badge
- No seed or hardcoded rate is used

**Activation:**
- After 3 days, nudges activate automatically without user action
- Calibration indicator clears
- After 30 days, nudge baseline transitions from short-history average to full 30-day rolling average silently

**Recalibration after gaps:**
- A data gap exceeding 14 consecutive days triggers a fresh cold start
- Nudges suppressed again until 3 new days accumulated
- Calibration indicator reappears

### F8 — Nudge Floor

- Effective baseline = `MAX(30-day rolling average, nudge_floor)`
- `nudge_floor` is configurable in Settings; ships unset (no floor enforced)
- When unset, the 30-day rolling average is used directly
- Prevents threshold becoming hypersensitive as dictation adoption matures
- User can set, adjust, or clear at any time

### F9 — Data Storage

- SQLite database at `~/Library/Application Support/KeyPulse/keypulse.db`
- Managed via GRDB
- Auto-pruned on app launch per configured retention period

**Schema:**

```sql
CREATE TABLE minute_buckets (
    id        INTEGER PRIMARY KEY AUTOINCREMENT,
    timestamp INTEGER NOT NULL,  -- Unix timestamp, start of minute
    count     INTEGER NOT NULL   -- Keystroke count for that minute
);

CREATE INDEX idx_timestamp ON minute_buckets(timestamp);
```

No other tables in v1. No key content, no application names, no user-identifiable data.

---

## Technical Architecture

```
┌──────────────────────────────────┐
│       CGEventTap Thread          │  .keyDown → increment counter only
│   Aggregates → 1-min buckets     │  Content discarded immediately
└──────────────┬───────────────────┘
               │ write every 60s
               ▼
┌──────────────────────────────────┐
│         SQLite Store (GRDB)      │  ~/Library/Application Support/KeyPulse/
│         minute_buckets table     │
└──────────────┬───────────────────┘
               │ query every 30s
               ▼
┌──────────────────────────────────┐
│        Rate Engine               │  Computes current rate + all baselines
│        Alert State Machine       │  Calibrating → Normal → Approaching
│                                  │  → Over Threshold → Snoozed
└──────┬───────────────┬───────────┘
       │               │
       ▼               ▼
┌────────────┐  ┌──────────────────┐
│  Menu Bar  │  │  Floating HUD    │  NSPanel, draggable, always-on-top
│  Popover   │  │  + NSSound       │  Tink (Approaching) / Basso (Over)
└────────────┘  └──────────────────┘
```

**Stack:**
- Language: Swift 5.9+
- UI: SwiftUI + AppKit (NSPanel, NSStatusItem, NSSound)
- Database: GRDB
- Input: Core Graphics (CGEventTap)
- Target: macOS 14 Sonoma+
- No notification centre usage (HUD replaces it)

**Entitlements:**
- Accessibility permission for input monitoring
- No network entitlement
- No iCloud entitlement

---

## Privacy Requirements

| Requirement | Implementation |
|---|---|
| No key content stored | keyCode discarded immediately after counter increment |
| No network access | No network entitlement in sandbox |
| Local data only | SQLite in app container; no iCloud; no external calls |
| User-controlled retention | Configurable in Settings; auto-pruned on each launch |
| Auditable | Codebase intended for open-source publication |

---

## v2 Candidates

- Per-keyboard source tracking (Voyager vs. built-in) via IOHIDManager
- Dictation session detection as a positive reinforcement signal
- Weekly improvement summary notification
- Export to CSV for personal trend analysis
- Configurable nudge floor default informed by real usage data

---

## Out of Scope (All Versions)

- Cloud sync
- Multi-user or shared device support
- Application-level tracking or content monitoring
- Mouse, trackball, or trackpad metrics
- Integration with third-party services
