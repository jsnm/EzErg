# Codebase audit tasks

Audited: 2026-09-08. Scope: current working tree, including uncommitted app source, models, persistence, Xcode configuration, tests, and the requirements in `SPEC.md`, `BUILD_SPEC.md`, and `FEATURES.md`.

Checked items are implementation-complete; pending execution and device validation are called out separately. Findings below are based on source inspection; device-dependent consequences are identified explicitly. The original audit changed no application code. Subsequent implementation progress is recorded below; the current app version is 1.0.12 (13).

Implementation completed: 2026-09-08. All 26 audit items now have source implementations and regression coverage where automation is possible. The iOS app, XCTest, and watchOS companion targets compile against their installed SDKs. Simulator test execution remains unavailable because this Xcode installation has no eligible iOS runtime. The H3 resistance transitions, BLE reconnect path, foreground interruptions, HealthKit permission variants, Apple Watch latency, cues, migration recovery screen, and 60-minute rendering profile still require the real-device checks listed in each item and in the validation section.

## Priorities and recommended order

- **P1 — High:** Address before relying on the app for recorded trainer workouts: data loss, trainer control, timing, and misleading measurements.
- **P2 — Medium:** Address after the reliability work: incorrect secondary behavior and missing specified functionality.
- **P3 — Low:** Polish, scale improvements, and documentation maintenance.

Implementation status: **26 of 26 implementation-complete**. Priority counts below describe the original audit scope.

Buckets: **Bug** means existing behavior is incorrect; **Feature** means a missing user capability; **Optimization** covers performance, architecture, and development workflow improvements. No unconditional P0 blocker was established by this audit.

Recommended sequence: B01/B05 (storage safety), B02/B03/B08 (trainer control), B04/B06/B07 (session lifecycle), O01/O02 (rendering and regression coverage), then measurement correctness and feature work. F01 is high priority for the promised Watch experience but must remain optional for workout execution.

| Bucket | P1 | P2 | P3 | Total |
| --- | ---: | ---: | ---: | ---: |
| Bug | 9 | 7 | 0 | 16 |
| Feature | 1 | 4 | 1 | 6 |
| Optimization | 2 | 0 | 2 | 4 |
| **Total** | **12** | **11** | **3** | **26** |

## Bugs

### P1 — High

- [x] **B01 — Preserve the database when container initialization fails.**
  - **Progress (2026-09-08):** Removed automatic store deletion and fatal-error retry. Added `StoreLoader` and a recovery screen that preserves files and offers retry. Added injected failure/recovery tests. Test execution, prior-format migration fixtures, and device recovery-screen validation remain pending; no schema change was introduced.
  - **Evidence:** `EzErg/EzErgApp.swift:33`, `makeContainer` and `clearPersistentStoreFiles`. Every container error triggers deletion of matching store files before retrying. There is no error classification, backup, or migration plan.
  - **Impact:** A schema incompatibility or other opening failure can erase workout history, custom templates, and settings. A second failure then terminates the app anyway.
  - **Done when:** Failed opening preserves the original store and presents recovery options; migrations are explicit and tested against prior stored formats. Fault-injection tests prove an opening failure never silently deletes user data.

- [x] **B02 — Implement acknowledged, serialized FTMS control procedures.**
  - **Evidence:** `EzErg/Managers/TrainerManager.swift:128`, `writeControlPoint`, `requestControl`, and characteristic discovery. Request Control is written immediately; the control point is never subscribed for indications, response codes are never handled, and there is no pending-command queue, write-error handling, or timeout.
  - **Impact:** Target writes can race control acquisition or another procedure. Rejected commands are invisible while the UI displays the requested watts. Actual Saris H3 behavior needs hardware verification. FTMS procedures return control-point indications; see the [Bluetooth SIG FTMS test suite](https://files.bluetooth.com/wp-content/uploads/dlm_uploads/2024/10/FTMS.TS_.p6.pdf).
  - **Done when:** Enable indications before requesting control, wait for the matching successful response, serialize commands, handle errors/timeouts/control loss, and coalesce superseded targets. Mock delayed/rejected responses and verify accepted targets on a real H3.

- [x] **B03 — Connect workout pause, resume, and end states to trainer control.**
  - **Evidence:** `EzErg/Managers/WorkoutEngine.swift:65`, `pause`, `resume`, `stop`, and the completion branch in `tick`. These only update app state and the ticker; no trainer pause/stop or load-release command is sent. `updateIntensity` still sends watts while paused.
  - **Impact:** Pausing or ending the on-screen workout leaves the last target in effect from the app's perspective; the trainer may continue imposing that load. Resume also does not explicitly restore trainer execution state.
  - **Done when:** Define and implement acknowledged start/resume/pause/stop behavior through B02, including completion and navigation away. Test paused intensity changes and verify physical resistance transitions on hardware.

- [x] **B04 — Save every run when restarting from the same workout screen.**
  - **Implemented (2026-09-08):** Added per-run save state that resets only when no unsaved snapshot remains. Duplicate end notifications reuse the saved result; consecutive-run and retry tests added. XCTest execution and UI validation pending.
  - **Evidence:** `EzErg/Features/Workout/WorkoutView.swift:12`, `didSaveSession`, the Start button, and `saveSessionIfNeeded` at line 312. Start becomes enabled after stop/completion, but the save flag is never reset.
  - **Reproduction:** Start → Stop → Start → Stop without leaving the screen. The second save exits at `guard !didSaveSession`.
  - **Done when:** Track save completion by session identity, or reset per-run state safely. Two consecutive runs persist two distinct sessions with their own samples; repeated end notifications cannot duplicate either session.

- [x] **B05 — Propagate persistence errors instead of reporting successful saves.**
  - **Progress (2026-09-08):** PersistenceManager fetch/write methods now throw. Startup and Builder show recoverable errors; failed template saves retain the same object for retry. Workout saving retains its snapshot, blocks restart/back navigation until saved, and marks success only after commit. Added injected save-failure tests for sessions, templates, and seeding. XCTest execution, fetch-failure injection, and broader session lifecycle ownership (B07) remain pending.
  - **Evidence:** `EzErg/Managers/PersistenceManager.swift:92` catches save errors with `assertionFailure`; fetch methods use `try?` and return empty results. `WorkoutView:337` still sets `didSaveSession = true`, and `BuilderView:102` displays “Saved to presets.”
  - **Impact:** Release builds can silently lose a session or template and suppress retry. Fetch failures can also be mistaken for an empty database and trigger seeding/default settings creation.
  - **Done when:** Fetch/save methods return errors; callers show recoverable failures and mark success only after a successful save. Retain unsaved session data for retry and avoid duplicate inserts or reseeding after an error. Test a failing persistence implementation.

- [x] **B06 — Base progression on a monotonic clock rather than wakeup counts.**
  - **Evidence:** `EzErg/Managers/WorkoutEngine.swift:84` sleeps one second after each iteration; `tick` adds exactly one second irrespective of the actual delay. Pausing cancels the sleep and resuming starts a fresh full second.
  - **Impact:** Main-thread delays accumulate into longer intervals. Repeated subsecond pause/resume cycles discard active time. A suspended app cannot reconstruct elapsed time correctly.
  - **Done when:** Inject a monotonic clock and derive active elapsed time from start/resume anchors and accumulated pause durations. Test delayed wakeups, fractional pauses, exact boundaries, and completion without real-time sleeps. Keep targets bounded and never synthesize sensor readings for missed time.

- [x] **B07 — Own active sessions and their finalization outside view lifecycle callbacks.**
  - **Evidence:** `EzErg/Features/Workout/WorkoutView.swift:6` owns the engine; persistence depends on its `.onChange(of: engine.state)`. `AppRootView` has no scene-phase handling, and no code disables idle sleep during a workout. `onDisappear` only stops HR monitoring.
  - **Impact:** Automatic screen lock/backgrounding has no defined workout policy despite the foreground-only requirement. Completion and saving depend on a mounted view observing a state change; switching tabs or losing the view must be exercised explicitly.
  - **Done when:** A shared session coordinator owns start/end, summary construction, and exactly-once persistence. Prevent idle lock while active, restore normal behavior afterward, and explicitly pause or stop on leaving the foreground. Verify tab changes, interruptions, and completion while another tab is selected. Background workout execution is outside the current spec.

- [x] **B08 — Distinguish a BLE connection from a trainer ready for ERG control, and recover failures.**
  - **Evidence:** `TrainerManager.swift:192` sets `.connected` before service discovery; discovery errors/missing characteristics return silently. `startScan` has no timeout; Home disables the scan button while scanning. Disconnect only clears state, and there is no resume/reconnect logic. Non-powered-on central-state changes do not directly clear cached measurements or characteristics.
  - **Impact:** An incompatible or incompletely discovered device unlocks workouts; an empty scan can strand the UI indefinitely; a dropped connection has no active-workout recovery path. Discovery matches any FTMS advertisement, so capability checks matter.
  - **Done when:** Add discovering/acquiring-control/ready/error states; gate execution on readiness; expose scan cancellation and timeout/retry; centralize cleanup; and reconnect the intended trainer with bounded retries on disconnect/app resume. Reacquire control before restoring the current target. Test each state transition and validate on hardware.

- [x] **B09 — Keep missing or stale trainer data distinct from measured zero watts.**
  - **Evidence:** `WorkoutEngine.swift:165` replaces missing power with `0`; `WorkoutView.swift:341` averages every sample and counts it toward compliance. `TrainerManager.swift:95` retains cadence when its flag is absent, may partially update fields before rejecting truncated data, and has no freshness timestamps.
  - **Impact:** Disconnects and data gaps become fictitious zero-power readings, distorting averages and compliance. Old cadence/power can continue to appear current when notifications cease.
  - **Done when:** Store measurement availability and freshness, parse packets before publishing coherent updates, and define how multipart packets preserve fields until expiry. Render gaps and calculate summaries using valid measurement coverage, preserving real zero readings. Test missing flags, truncation at each optional field, stopped notifications, and disconnect/reconnect.

### P2 — Medium

- [x] **B10 — Expire old HR readings and restart monitoring reliably after navigation.**
  - **Evidence:** `HealthManager.swift:57` accepts the latest sample from ten minutes ago, discards its timestamp, and leaves `currentHeartRate` unchanged on an empty/error result. `stopMonitoring` does not clear it. `WorkoutView.swift:82` starts monitoring only when authorization changes, but always stops it on disappearance.
  - **Impact:** Old HR is repeatedly saved as current. Returning from another tab with authorization already `.authorized` does not produce the state transition needed to restart the timer.
  - **Done when:** Carry source timestamps, expire readings, ignore late callbacks from stopped monitoring, and start/stop idempotently from the active session lifecycle. Test empty queries, stale results, tab return, and ended sessions.

- [x] **B11 — Model HealthKit authorization-request completion accurately.**
  - **Evidence:** `HealthManager.swift:31` maps the authorization completion Boolean directly to `.authorized`/`.denied`.
  - **Impact:** Successful completion of the request is represented as read access, although HealthKit deliberately does not reveal read denial. Request errors are conflated with denied access. See [Apple’s HealthKit authorization documentation](https://developer.apple.com/documentation/healthkit/hkauthorizationstatus).
  - **Done when:** Separate request completion/errors from data availability, use neutral no-data messaging, and keep workouts functional regardless of permission. Verify both an empty store and denied reads without claiming to distinguish them.

- [x] **B12 — Persist actual active duration and a consistent runtime configuration snapshot.**
  - **Evidence:** `WorkoutView.swift:312` saves `template.durationSeconds` even after an early stop, reads the current mutable `settings.ftpWatts`, and stores only the final intensity. The engine captured FTP at start; Settings remains available through the tab bar.
  - **Reproduction:** Start a 20-minute workout, stop after a minute: stored duration is still 1,200 seconds. Change FTP in Settings during a run: the saved FTP can differ from that used by the engine.
  - **Done when:** Persist planned duration separately from active elapsed duration and use the engine's start snapshot. Preserve intensity changes through recorded targets/events with explicit semantics for the session-level intensity. Test paused/stopped runs and mid-workout settings changes; display duration/status in History.

- [x] **B13 — Keep the live target graph faithful to targets already executed.**
  - **Evidence:** `WorkoutView.swift:377`, `TargetProfileGraph.targetWatts`, recalculates the entire template with the latest intensity and live settings FTP. `targetPath` uses those values for past and future blocks, while the engine captured FTP at start and samples contain historical target watts.
  - **Impact:** Adjusting intensity redraws earlier intervals at watts that were never commanded; changing Settings FTP can make the profile disagree with engine targets.
  - **Done when:** Plot the executed portion from timestamped/active-time target samples and the upcoming portion from the engine's current configuration. Test a mid-interval intensity change and a Settings FTP change without rewriting the past.

- [x] **B14 — Preserve builder edits when changing duration.**
  - **Evidence:** `EzErg/Features/Builder/BuilderView.swift:65` replaces the entire target array with 70% blocks on every duration selection.
  - **Reproduction:** Customize a block, then extend 20 minutes to 30 minutes. All previous edits disappear.
  - **Done when:** Preserve the common prefix when resizing, append defaults only for new blocks, and handle truncating edited blocks deliberately. A duration extension preserves every existing target; edits also clear any stale “Saved” message.

- [x] **B15 — Validate FTP, templates, and target watt bounds before execution.**
  - **Evidence:** `SettingsView.swift`, `SettingsForm`, binds an unrestricted integer to FTP. `WorkoutEngine.swift:145` converts computed doubles directly to `Int`; only `TrainerManager.setTargetWatts` clamps to 0…2000. Template constructors do not enforce positive duration, valid targets, or matching block coverage; `TargetDataCoder` silently substitutes an empty array on decoding failure.
  - **Impact:** Zero/negative FTP and oversized values can produce invalid displayed targets or disagreement with transmitted watts. Nonfinite/out-of-range values from malformed stored data can trap at numeric conversion; an empty decoded workout still runs with no target command.
  - **Done when:** Validate and visibly reject invalid settings/templates, require finite bounded values and coherent duration/block coverage, and use one validated commanded target in the engine, display, and samples. Distinguish corrupt target data from a valid empty value. Test invalid and boundary inputs.

- [x] **B16 — Align supported iOS versions across the app, tests, and specification.**
  - **Implemented (2026-09-08):** Project, app, and test deployment targets now use iOS 18.6. SPEC.md and BUILD_SPEC.md reflect that minimum and the iPhone 13 Pro Max test device. Project format validation passed; building/testing on the oldest supported OS remains pending Xcode platform installation.
  - **Evidence:** `EzErg.xcodeproj/project.pbxproj:341` and `:381` set the app minimum to 18.6; test configurations at `:409` and `:432` require 26.2. `SPEC.md`/`BUILD_SPEC.md` promise iOS 17+.
  - **Impact:** The app excludes the documented iOS 17 audience and the test bundle cannot exercise supported 18.6 devices/simulators.
  - **Done when:** Set consistent deployment targets to the intended support floor, resolve any resulting API availability requirements, and build/test at the oldest supported OS. If the product minimum is intentionally higher, update the specifications explicitly.

## Features

### P1 — High

- [x] **F01 — Provide a real Apple Watch live-HR integration.**
  - **Gap:** `HealthManager.swift` polls the iPhone HealthKit database; the project has no Watch target, live workout data source, or mirrored workout session. Polling stored samples alone does not implement the specified Watch-to-phone live stream.
  - **Done when:** Implement an appropriate Watch workout and live data transport, such as [Apple’s mirrored workout architecture](https://developer.apple.com/videos/play/wwdc2023/10023/), and validate freshness on a paired iPhone/Watch. Define and display availability/latency; keep the workout usable without the Watch. Depends on B10/B11.

### P2 — Medium

- [x] **F02 — Implement interval audio/haptic cues.**
  - **Gap:** `SettingsView` exposes `audioCuesEnabled`, but no execution code reads it and no transition cues exist, despite `SPEC.md` and `FEATURES.md`.
  - **Done when:** Emit defined countdown/transition/completion cues from engine events, honor settings, and avoid duplicate cues after pause/resume or delayed ticks. Validate sound/haptics on a device.

- [x] **F03 — Add an explicit wattage override during workouts.**
  - **Gap:** `WorkoutView` only provides a global intensity multiplier. `SPEC.md` separately calls for manual wattage override.
  - **Done when:** A rider can set a bounded watt target, see that override is active, and return to the plan with defined interval-boundary behavior. Route changes through acknowledged trainer commands and save the actual target history. Depends on B02/B15.

- [x] **F04 — Add editable target palettes and clear absolute-watts editing.**
  - **Gap:** `BuilderView.swift:12` uses a fixed five-value percentage palette; no long-press editor/add action exists. Even in Watts mode the grid displays percentages and only converts to watts when saving.
  - **Done when:** Users can add/edit saved palette values, edit and see targets in the selected units, and save/reopen a template without changing its meaning. Include accessible block-position/value labels and practical touch targets.

- [x] **F05 — Expose custom-template editing and deletion.**
  - **Gap:** Builder always creates a new template; Home only starts templates. Persistence has delete methods but there are no user-facing edit/delete actions. This is a usability extension beyond the explicit v1 builder requirements.
  - **Done when:** Users can reopen, rename, modify, and delete a custom workout without creating duplicates; historical sessions keep their snapshots. Distinguish bundled presets from custom templates and use deliberate deletion UX.

### P3 — Low

- [x] **F06 — Complete the specified preset selection and intensity shortcuts.**
  - **Gap:** `PersistenceManager.seedTemplatesIfNeeded` seeds three presets rather than the specified four to eight. Workout intensity has a slider but no 0.85/0.90/1.00/1.05 shortcuts specified in `SPEC.md`.
  - **Done when:** Add enough distinct, validated presets to meet the agreed count and the quick intensity selections before start. Seed new built-ins by stable identity/version so existing installations receive them without duplicating custom workouts.

## Optimizations

### P1 — High

- [x] **O01 — Eliminate repeated full-sample scans while rendering the live graph.**
  - **Evidence:** `WorkoutView.swift:402` builds `allWatts` by mapping every sample; `minWatts`/`maxWatts` repeat that work. `yPosition` at line 538 invokes them for each point drawn by `actualPath`. Target access also repeatedly decodes `targetsBlob` through the computed `targets` getter.
  - **Impact:** Drawing N recorded points performs approximately quadratic sample work per redraw on the UI thread. Cost increases throughout a long session and can exacerbate B06. This complexity follows from the code; no device frame-time benchmark was run.
  - **Done when:** Compute decoded targets and scale bounds once per render/update, use cached/incremental extrema where appropriate, and decimate only display data when needed. Keep full samples for persistence. Profile a 60-minute session and demonstrate roughly linear or bounded drawing work with responsive controls.

- [x] **O02 — Build deterministic regression coverage around the critical managers.**
  - **Evidence:** `EzErgTests/WorkoutEngineTests.swift` has only three static-helper tests: two scaling calculations and one block-index clamp. No live progression, pause/resume, intensity-update, parser, command queue, or persistence error tests exist.
  - **Done when:** Inject clock, trainer transport, and persistence seams; test the failure cases in B01–B15 alongside their fixes. Cover 4x4/30-30 preset duration consistency, sample save/reload order, end-state idempotency, and rejected BLE commands. Run the shared test scheme in CI and maintain a separate H3/Watch device-validation checklist. Extend the existing test target rather than creating a duplicate.

### P3 — Low

- [x] **O03 — Bound History fetching and avoid rebuilding presentation data repeatedly.**
  - **Evidence:** `HistoryView.swift:6` queries all sessions and filters them in memory for 30-day trends; its computed `dateFormatter` creates a formatter per access. Detail rendering enumerates raw relationship samples and repeatedly decodes template targets.
  - **Done when:** Use a date-filtered summary query for trends, incremental history loading where justified, reusable date formatting, and one prepared chronological detail dataset with an explicit active-time axis. Validate save/reload ordering and profile a large seeded history before selecting chart downsampling thresholds. Keep raw samples intact.

- [x] **O04 — Reconcile repository guidance and exclude local build products.**
  - **Evidence:** `AGENTS.md` says no test target exists, but `EzErgTests` and the shared scheme exist. `BUILD_SPEC.md` says session intensity remains constant while the UI supports live changes. The working tree contains untracked `.DerivedData/`, and there is no repository `.gitignore`.
  - **Done when:** Update guidance to describe the actual test target, intended runtime intensity semantics, and verified build destination. Ignore derived build products and user-specific Xcode state without removing shared schemes or user files. Keep documented features distinguished from unfinished tasks.

## Validation limits and follow-up

- Inspected all app Swift files, model/persistence code, the three existing tests, project settings, shared scheme, entitlements, and specification documents.
- Compiled the iOS app and XCTest targets with the iOS Simulator 26.5 SDK, and compiled the watch companion with the watchOS Simulator 26.5 SDK. Full scheme execution remains unavailable because Xcode reports no eligible installed iOS runtime; no XCTest execution pass is claimed.
- After installing a compatible simulator runtime, enumerate destinations and run the shared test scheme on iOS 18.6 or later. Do not assume a particular simulator model is installed.
- No live H3, HealthKit permission flow, paired Watch session, simulator UI, or prior-version database migration was exercised. Hardware-sensitive tasks require device validation; suspected lifecycle/rendering consequences require the specific acceptance checks above.
- Preserve the user's existing working-tree changes when implementing this backlog. Every subsequent application code change must include the version/build bump required by `AGENTS.md`.
