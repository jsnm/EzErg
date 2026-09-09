# Repository Guidelines

## Project Structure & Module Organization
- `EzErg/` holds the SwiftUI app source.
- `EzErg/App/` contains the app root and entry wiring.
- `EzErg/Features/` is organized by screen (Home, Builder, History, Settings).
- `EzErg/Managers/` contains service-layer components (trainer, health, persistence).
- `EzErg/Models/` and `EzErg/Persistence/` define domain data and storage.
- `EzErg/Assets.xcassets/` and `EzErg/Resources/` store images and bundled assets.
- `EzErg.xcodeproj/` is the Xcode project definition.

## Build, Test, and Development Commands
- Open in Xcode: `open EzErg.xcodeproj`
- Build (CLI): `xcodebuild -scheme EzErg -destination 'generic/platform=iOS Simulator' build`
- Run in simulator: build from Xcode, then select a simulator and press Run.
- Tests (CLI): first select an installed iOS 18.6+ simulator, then run `xcodebuild -scheme EzErg -destination 'platform=iOS Simulator,name=<installed device>' test`.

## Coding Style & Naming Conventions
- Swift 5.9+, SwiftUI, iOS 18.6+; the watch companion supports watchOS 11+.
- Indentation: 2 spaces per level (default Xcode formatting).
- Types and views use `UpperCamelCase` (e.g., `WorkoutEngine`, `HistoryView`).
- Methods/vars use `lowerCamelCase`; booleans prefer `is`/`has` prefixes.
- Keep feature-specific views and models in their respective `Features/<Feature>/` folders.

## Testing Guidelines
- `EzErgTests/` is the shared XCTest target. Extend it rather than creating another test target.
- Name test files after the type under test (e.g., `WorkoutEngineTests.swift`).
- Focus first on scheduling logic, FTP scaling, and trainer command queues.

## Commit & Pull Request Guidelines
- Only “Initial Commit” exists; no convention established yet.
- Prefer short, imperative commit messages (e.g., “Add workout interval builder”).
- PRs should include: scope summary, manual test notes, and screenshots for UI changes.
- Link issues or specs where applicable (`SPEC.md`, `BUILD_SPEC.md`).

## Configuration & Notes
- HealthKit and Bluetooth require device testing; simulators won’t provide live data.
- Update configuration and feature expectations in `BUILD_SPEC.md` and `SPEC.md`.

## Versioning Rules
- Use semantic versioning for app versioning in `MARKETING_VERSION` (`MAJOR.MINOR.PATCH`).
- Every code change must include a version bump before handoff; default to incrementing `PATCH`.
- Increment `CURRENT_PROJECT_VERSION` (build number) with each version bump.

## App Development Best Practices
- Keep domain logic in managers (`WorkoutEngine`, `TrainerManager`, `PersistenceManager`) and keep SwiftUI views focused on rendering and user interaction.
- Maintain a single source of truth for runtime state: create shared managers as `@StateObject` at app/root level and pass them into child views as dependencies.
- Keep workout timing deterministic and resilient to UI interactions; prefer task-driven tick loops over run-loop-dependent behavior for progression-critical timing.
- Ensure target progression is monotonic and bounded by template duration and block count; clamp indices and durations defensively.
- Parse FTMS/Indoor Bike Data defensively using flags for optional fields; never assume all fields are present in every packet.
- Treat Bluetooth state transitions explicitly (`poweredOff`, `unauthorized`, `didFailToConnect`, disconnect cleanup) and clear stale sensor values on disconnect/reconnect.
- Always surface both commanded target and measured trainer output in workout UX (target watts, actual watts, cadence) so control accuracy is visible during intervals.
- Keep HealthKit optional and non-blocking; denied/unavailable permissions must never block workout execution.
- Persist workouts atomically at end states (`completed`, `stopped`) and include summary metrics plus raw samples needed for later graphing.
- Add/maintain unit tests for: interval/block progression, intensity scaling updates during active workouts, pause/resume timing continuity, and FTMS parsing edge cases.
- Validate trainer-related changes on real hardware before handoff; simulator-only verification is not sufficient for BLE/HealthKit behavior.
