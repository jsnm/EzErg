# Build Spec: Saris H3 Simple Control App

## Technical Decisions

### Platform and Frameworks
- iOS 18.6+ (Swift 5.9+); app and unit-test deployment targets must match.
- Physical test device: iPhone 13 Pro Max running iOS 18.6 or later.
- UI: SwiftUI
- Bluetooth: CoreBluetooth + Fitness Machine Service (FTMS)
- Health data: HealthKit (heart rate)
- Persistence: SwiftData (preferred) or Core Data fallback
- Charts: Swift Charts (iOS 16+)

### BLE and Trainer Control
- Use FTMS to control ERG mode and target wattage.
- Maintain a single TrainerManager that owns scan/connect/control.
- Prefer command queue with debounce to avoid rapid successive writes.
- Recovery strategy: on disconnect, attempt reconnect and resume workout state. Workout commands are sent only while the trainer is ready; otherwise the latest intent is kept and sent once control is granted.
- A first connection, and each linked setup stage, has a 15-second limit. A reconnect waits for the trainer without a limit.
- Result 0x05 (control not permitted) requests control again. After three recoveries with no accepted target, pause or stop, it is a connection problem with a Reconnect button. Other refusals are warnings.

### Sampling
- Power sample cadence: 1 Hz (configurable up to 5 Hz if needed).
- HR sample cadence: read latest HealthKit sample on a timer (1 Hz).
- Store samples only while workout is active and app in foreground.

### Data Storage Strategy
- Local-only storage.
- Store raw samples plus summary stats for quick list rendering.
- File-backed database (SwiftData/Core Data) to support queries and trends.

## Project Architecture

### Modules
- **App**: entry point, dependency wiring.
- **Features**: Home, Workout, Builder, History, Settings.
- **Managers**: TrainerManager, WorkoutEngine, HealthManager, Persistence.
- **Models**: domain entities and DTOs.

### State Flow (high level)
- Home connects trainer -> WorkoutEngine controls intervals -> samples stored -> summary computed -> saved to DB -> History shows results.

### Key Services
- **TrainerManager**
  - Scan, connect, discover FTMS characteristics.
  - Set ERG target wattage.
  - Read current power.
- **WorkoutEngine**
  - Owns active workout state and interval scheduling.
  - Applies FTP scaling and intensity.
  - Handles pause/resume/stop and transitions.
- **HealthManager**
  - Requests HealthKit permissions.
  - Reads live heart rate from Apple Watch.
- **Persistence**
  - Save/load workouts and workout history.

## Data Model

### WorkoutTemplate
- `id: UUID`
- `name: String`
- `createdAt: Date`
- `blockSizeSeconds: Int` (default 30)
- `durationSeconds: Int`
- `targetMode: TargetMode` (`percentFtp` or `absoluteWatts`)
- `targets: [Double]` (one value per block)

### WorkoutSession
- `id: UUID`
- `templateId: UUID?`
- `name: String`
- `startedAt: Date`
- `endedAt: Date?`
- `status: SessionStatus` (`completed`, `stopped`)
- `ftpWatts: Int`
- `intensityMultiplier: Double`
- `blockSizeSeconds: Int`
- `durationSeconds: Int`
- `targetMode: TargetMode`
- `targets: [Double]`
- `summary: WorkoutSummary`

### WorkoutSample
- `id: UUID`
- `sessionId: UUID`
- `timestamp: Date`
- `targetWatts: Int`
- `actualWatts: Int`
- `heartRateBpm: Int?`

### WorkoutSummary
- `avgPower: Int`
- `maxPower: Int`
- `avgHr: Int?`
- `maxHr: Int?`
- `compliancePercent: Double` (time within +/- X watts of target)

### Settings
- `ftpWatts: Int`
- `defaultTargetMode: TargetMode`
- `audioCuesEnabled: Bool`

### Enums
- `TargetMode`: `percentFtp`, `absoluteWatts`
- `SessionStatus`: `completed`, `stopped`

## Domain Rules
- Block size fixed at 30s for builder v1.
- Intensity starts from the pre-workout selection and can change during a session. Every sample records the effective target so history preserves those changes; the session-level value is the starting intensity.
- If `targetMode == percentFtp`, targets are stored as decimal percentages (e.g., 0.85).
- If `targetMode == absoluteWatts`, targets are stored as watts and still scaled by intensity.
- Effective target watts are computed per block at runtime and persisted in samples.

## UI Structure

### Home
- Connection status, presets list, start button.

### Workout
- Large target watts, timer, interval label, HR, progress bar.
- Controls: pause/resume/stop, intensity indicator.

### Builder
- Total duration picker.
- Timeline grid of 30s blocks.
- Target palette and tap-to-cycle.

### History
- List with summary stats.
- Detail view with target vs actual chart and interval breakdown.

### Settings
- FTP input, default target mode, audio cues.

## Testing Approach
- Unit tests for FTP scaling and interval scheduling.
- Integration tests for TrainerManager command queue behavior (mock BLE).
- Sample data generator for History view testing.

## Open Questions
- FTMS support validation for Saris H3 (characteristics and control point).
- Compliance threshold default (e.g., +/- 5% or +/- 10 watts).
- Store samples at 1 Hz or variable based on performance.

## Storage opening recovery
- Database-opening errors preserve existing store files and show a retry screen. The app does not silently reset storage or start an empty replacement store.
- Schema version 2 adds measurement-validity, planned-duration, built-in-template, and editable-palette fields with defaults. Before the first v2 opening, the store, WAL, and SHM files are copied to a versioned migration backup; an opening failure leaves both originals and backup intact.

## Persistence failure handling
- Explicit persistence reads/writes propagate errors; initialization and save screens show retryable failures.
- Failed workout saves retain the same in-memory snapshot for retry and prevent starting another run or leaving through Back until saved. Each new run resets save completion.
- Failed Builder saves retain the submitted template and lock editing until retry succeeds. Unsaved Builder snapshots are not durable across process termination.
- `RideCheckpointStore` keeps one JSON value copy of the active or unsaved ride in Application Support. The session's `id` is the run ID, so recovery saves it at most once. An unreadable checkpoint is set aside, not deleted.

## Watch commands
- The phone opens the Watch app with `startWatchApp`. It also sends the latest ride's start date and the last stop date, as the application context (kept until the Watch is available, newest only) and as a message when the Watch is reachable. Sending both dates means a new ride cannot hide a missed stop.
- The Watch ends its workout when that ride is over, and ends then restarts it when a newer ride has begun. A context alone never starts a workout on an idle Watch, because it can be old. A workout started on the Watch after the last stop is left alone.

## Class deinitializers
- The targets default to MainActor isolation, so the compiler gives each class a main-actor deinitializer. On iOS 18, the Swift runtime can abort ("pointer being freed was not allocated") when such an object is released outside a task.
- Give every non-`@Model` class `nonisolated deinit {}` while the minimum OS is affected. The iOS 18.6 CI jobs cover this.
