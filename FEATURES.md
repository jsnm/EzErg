# Build Plan (Discrete Phases)

## Phase 0: Project Scaffolding
- Initialize Xcode project with SwiftUI, iOS 18.6 target, watchOS 11 companion, and app icon placeholder.
- Add SwiftData/Core Data model file with initial entities.
- Create basic app shell with tab or navigation structure and placeholder screens.

## Phase 1: Core Data Model + Persistence
- Define data models for WorkoutTemplate, WorkoutSession, WorkoutSample, WorkoutSummary, and Settings.
- Implement Persistence layer with CRUD for templates and sessions.
- Seed a few preset WorkoutTemplates.

## Phase 2: Trainer Connectivity (BLE)
- Implement TrainerManager with BLE scan/connect/disconnect.
- Discover FTMS service and required characteristics.
- Implement setTargetWatts and readCurrentPower APIs.

## Phase 3: Workout Engine
- Implement WorkoutEngine interval scheduler (30s blocks).
- Apply FTP scaling and intensity multiplier.
- Integrate with TrainerManager to send target watts per block.
- Emit workout state for UI updates.

## Phase 4: Workout Execution UI
- Build Workout screen with target watts, timer, interval label, progress bar.
- Wire start/pause/resume/stop controls.
- Add audio/haptic cues for interval transitions.

## Phase 5: Builder UI (Dead Simple)
- Build duration picker and 30s block timeline.
- Implement tap-to-cycle target palette.
- Save custom templates to persistence.

## Phase 6: Presets + Home
- Build Home screen showing connection status and preset list.
- One-tap start flow to begin a workout with intensity slider.

## Phase 7: HealthKit Heart Rate
- Implement HealthManager with HealthKit authorization.
- Display live HR on Workout screen.
- Persist HR samples in WorkoutSample.

## Phase 8: History + Trends
- Implement History list and Workout detail views.
- Render target vs actual chart and interval breakdown.
- Add simple trend charts for avg power and avg HR.

## Phase 9: Polish + Validation
- Add error states (no trainer, permissions denied).
- Improve empty states and basic UX copy.
- Add unit tests for FTP scaling and scheduler.
