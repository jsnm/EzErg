# Saris H3 Simple Control App Spec

## Overview
A minimalist iPhone app that connects to a Saris H3 trainer and runs interval workouts by setting target wattage (ERG mode). The app offers a few presets, a dead-simple custom builder, FTP-based scaling, Apple Watch heart rate display, and local workout history.

## Goals
- Fast, reliable trainer control with minimal UI friction.
- Preset workouts plus a one-screen custom builder.
- FTP-based scaling with a simple intensity adjustment.
- Store workouts and show performance over time.

## Non-Goals
- GPS/route tracking, social features, training plans, or multi-sensor support beyond trainer control.
- Background workout execution (app stays foregrounded).

## Platform
- iOS 18.6+ (SwiftUI)
- Physical testing includes iPhone 13 Pro Max running iOS 18.6 or later.
- Bluetooth Low Energy
- Local storage only

## Core Features

### Trainer Connection
- BLE scan lists the trainers found (FTMS, or a Saris/H3 name); the rider chooses one. Connecting can be cancelled.
- Connection status and current power display.
- Automatic reconnect after a dropout and on app resume, only for the trainer chosen this session and never after the rider disconnects it.
- A command the trainer refuses shows a warning and keeps the connection.

### Workout Presets
- 4-8 built-in workouts (e.g., 20 min steady, 4x4, 30/30s).
- One-tap start.
- Live view: current interval, time remaining, target watts.

### Custom Workout Builder (Dead Simple)
- Set total duration (e.g., 20/30/45/60 min).
- Timeline divided into 30s blocks.
- Tap blocks to cycle through saved targets (default palette: 55%, 70%, 85%, 100%, 120% FTP).
- Long-press a target to edit or add a new target.
- Save workout locally.

### FTP + Scaling
- User-entered FTP (watts) in Settings.
- Each workout stores interval targets as %FTP or absolute watts.
- Intensity multiplier applies globally to a workout (e.g., 0.85-1.20).
- Effective target watts:
  - If %FTP: `FTP * intervalPercent * intensity`
  - If absolute: `intervalWatts * intensity`
- Start screen includes an Intensity slider with quick presets (0.85, 0.90, 1.00, 1.05).

### Workout Execution
- ERG mode on for all workouts (single toggle optional later).
- Audio/haptic cues when the target is about to change or changes, and at the end; none between blocks with the same target.
- Pause/resume/stop. Stop asks for confirmation.
- If the trainer connection is lost during a workout, show a notice with reconnection status or a Reconnect button. The workout clock keeps running.
- Manual override to set wattage on the fly.

### Apple Watch Heart Rate
- Live HR via HealthKit from paired Apple Watch. Starting a workout opens the Watch app; ending it stops the Watch, even if it was out of range at the time.
- Display current HR on workout screen.
- Store HR samples with the workout if permission granted.
- If unavailable or denied, show "--" and continue.

### Workout History + Trends
- Save each completed (or stopped) workout locally.
- History list with date, workout name, duration, avg power, avg HR.
- Workout detail view: target vs actual graph, interval breakdown, compliance %.
- Simple trends: avg power and avg HR over time (weekly or 30-day).

## Data Capture
- Power samples every 1-5 seconds during workout.
- HR samples aligned to power timestamps.
- Save summary stats:
  - Avg/max power
  - Avg/max HR
  - Compliance % (time within +/- X watts of target)

## Data Storage
- Local only (Core Data or lightweight SQLite/JSON).
- Models keyed by workout id + timestamp.

## UX / Screens
- Home: connection status, presets list, start button.
- Workout: large target watts, timer, interval name, HR, simple progress bar.
- Builder: one-screen timeline editor with target palette.
- History: list and detail views.
- Settings: FTP, default %FTP toggle, audio cues.

## Assumptions
- Saris H3 supports FTMS/ERG control over BLE.
- App remains foreground during workouts.

## Success Criteria
- Connect to trainer in under 10 seconds.
- Start a preset in <= 2 taps.
- Interval wattage changes are accurate and timely.
- Builder can create a simple workout in under 60 seconds.

## Storage opening recovery
- Database-opening errors preserve existing store files and show a retry screen. The app does not silently reset storage or start an empty replacement store.
- Schema version 2 uses additive fields with defaults. Before its first opening, the store and sidecar files are copied to a versioned migration backup. Failed migration/opening attempts preserve the source files and expose Retry.

## Persistence failure handling
- Explicit persistence reads/writes propagate errors; initialization and save screens show retryable failures.
- Failed workout saves retain the same in-memory snapshot for retry and prevent starting another run or leaving through Back until saved. Each new run resets save completion.
- Failed Builder saves retain the submitted template and lock editing until retry succeeds. Unsaved Builder snapshots are not durable across process termination.
- An active or unsaved workout is checkpointed to disk every 10 seconds, when the app leaves the foreground, and when it ends. If the app closes first, the next launch saves it to History as stopped (or completed, if it had finished) and says so. It never resumes on its own.
