# EzErg architectural audit

Date: 2026-09-08. Scope: current working tree, app version 1.0.13, including the iPhone app, Watch companion, persistence, tests, shared scheme, and CI configuration. This began as a source audit; finding status and verification evidence are updated as implementation proceeds. Existing TASKS.md completion marks are not evidence of runtime validation.

The app has a suitable foundation for its size: SwiftUI feature folders, a root-owned session coordinator, main-actor UI state, an injectable monotonic time source, a serialized FTMS queue, optional HealthKit, and error propagation for explicit repository operations. Keep these choices. The next architectural investment should make session transitions, trainer acknowledgements, and storage boundaries consistent. A framework rewrite or a view model for every view would not resolve those problems.

Priorities: P1 means resolve before relying on recorded trainer sessions; P2 means address in the next architecture iteration. Source-established behavior is distinguished from effects that still need runtime/device verification.

## P1 findings

### A01 — Complete terminal transitions before notifying observers or saving

Status: **Implemented in 1.0.13 (build 14).** `WorkoutEngine` now validates all state changes through one transition function, rechecks state after advancing time, freezes a typed terminal event with a run ID and authoritative end timestamp, sends the trainer stop command, publishes the terminal state, and then emits the event. The coordinator finalizes from that event without observing `@Published` state or calling `refresh()`, and rejects a second active start at its public boundary. Successful finalization is deduplicated by run ID while failed saves retain the same terminal snapshot for retry.

Verification: **App target compile passed** and **XCTest target compile passed** with Xcode 26.6 and the iOS 26.5 SDK using unsigned, isolated target builds. Deterministic tests cover pause and stop at the exact duration boundary, single terminal emission, run-ID persistence deduplication, stop-before-event ordering, timestamp identity, and active-run start rejection. **Test execution is blocked** because no eligible iOS simulator runtime is installed; `xcodebuild -showdestinations` exposes only the simulator placeholder. Trainer hardware behavior was not changed by A01 and no H3 device check was run.

Original evidence: [WorkoutEngine.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Managers/WorkoutEngine.swift), `pause`, `stop`, and `refresh`; [WorkoutSessionCoordinator.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Managers/WorkoutSessionCoordinator.swift), the former state subscription and finalizer.

The coordinator saved synchronously inside `engine.$state.sink`. Both terminal paths assigned `state` before assigning `endedAt` and sending the trainer stop. Consequently, summary construction and the database save ran before the stop command was enqueued. The finalizer used a fallback date because the real end timestamp was not yet assigned. Apple documents that `@Published` emits during `willSet`, so subscribers can see the new event alongside old object state. [Published documentation](https://developer.apple.com/documentation/combine/published).

There was also a definite transition bug: `pause()` called `refresh()`, which could complete the workout, then unconditionally changed it to paused. `stop()` could similarly overwrite completion with stopped. Resume could then operate on a run already finalized. Public start methods relied on disabled UI controls instead of rejecting an already active run.

Recommendation: one transition function validates legal state changes, freezes a terminal result, issues the trainer-control intent, and publishes a completed transition. Emit a typed immutable end event after the engine's fields are consistent. Finalization consumes that event exactly once by run ID; it must not call back into `refresh()`. Recheck state after advancing time. Keep persistence work out of synchronous property observers.

Acceptance: pause and stop at/past the duration boundary preserve completion; repeated end events persist once; end timestamps agree; slow/failing persistence cannot delay issuing stop; a second start is rejected at the manager boundary.

### A02 — Connect acknowledged trainer state to workout execution

Evidence: [TrainerManager.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Managers/TrainerManager.swift), `TrainerControlling` (6), queue (40), control methods (199), delegate callbacks (294); [WorkoutEngine.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Managers/WorkoutEngine.swift), start/resume/target updates.

The queue serializes responses, but its public interface returns `Void`. The engine starts timing immediately and continues after rejected or timed-out commands. `currentTargetWatts` represents requested watts, with no accepted-target state. Stop is appended behind pending operations. `TrainerManager.fail` changes a label/state but does not reconcile the workout. There is no connection-attempt identity check on callbacks: an old disconnect callback can clean up a newer connection. Discovery/acquisition can hang without a connection-stage deadline.

Recommendation: expose typed command outcomes and connection events to the coordinator. Distinguish requested, pending, accepted, and measured watts. Use explicit starting/running/pausing/paused/stopping/interrupted states, with a documented disconnect policy and user-controlled resume. Give stop precedence over unsent target updates without violating the protocol's in-flight procedure rules. Scope queued operations and callbacks to a connection generation; reject stale events. Add bounded stage deadlines and retries. Validate protocol details against the trainer specification during implementation.

Acceptance: inject rejection, timeout, disconnect during acquisition, stale callbacks, and stop behind a target burst. No optimistic successful control state after failure; verify actual resistance transitions on the H3.

### A03 — Separate immutable workout data from SwiftData models

Evidence: [WorkoutEngine.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Managers/WorkoutEngine.swift), `activeTemplate` (24), start (53), `updateTarget` (158), sample creation; [WorkoutSessionCoordinator.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Managers/WorkoutSessionCoordinator.swift), active template and finalization; [WorkoutView.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Features/Workout/WorkoutView.swift), template/intensity inputs.

The engine retains the mutable `WorkoutTemplate` reference and repeatedly decodes its stored targets. Start-time validation is not an invariant if the object changes afterward. Samples created during execution are already SwiftData objects, and the finalizer only copies the array of references. The screen also maintains local intensity and a navigation-supplied template alongside the shared engine's configuration. Reopening a different template can display old runtime metrics with a new plan before Start.

Recommendation: validate once into a `WorkoutPlan` value containing a run ID, template identity/name, decoded blocks, duration, FTP, and initial intensity. Use value samples and typed target-change events in the engine. Map a frozen `SessionResult` into SwiftData at the persistence boundary. Have the active workout screen render the coordinator's active plan; keep pre-start editing state separate. Route to an active session by identity.

Acceptance: modifying/deleting a preset or changing Settings during a run cannot change its plan or saved snapshot; screen reentry shows the same intensity/run; core engine tests need neither SwiftData nor Bluetooth objects.

### A04 — Define transaction and durable recovery boundaries

Evidence: [PersistenceManager.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Managers/PersistenceManager.swift), save/delete methods; [SessionSaveState.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Managers/SessionSaveState.swift); [SettingsView.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Features/Settings/SettingsView.swift); [BuilderView.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Features/Builder/BuilderView.swift), palette save (150), template edits; [WorkoutSessionCoordinator.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Managers/WorkoutSessionCoordinator.swift), `handleScenePhase` (59).

Explicit repository errors are handled, but Settings directly changes persistent objects, palette saving uses `try?`, and edits/deletes remain pending in the shared context after a failed save. A later unrelated save can commit those mutations. Unsaved/active workouts exist only in memory; background handling pauses without checkpointing. App termination can therefore lose a whole run despite exactly-once protection within the current process. Apple warns that background scenes can be terminated. [ScenePhase documentation](https://developer.apple.com/documentation/swiftui/scenephase).

Recommendation: define draft/commit/cancel semantics for user edits and a repository-owned unit of work for session writes. Use stable run IDs for idempotent persistence. Retain UI `@Query` where appropriate, but make critical mutations explicit and report all failures. Add an atomic local checkpoint for active/unsaved results and startup recovery; this does not require background workout execution. Do not roll back the shared view context indiscriminately, because that can discard unrelated edits. SwiftData's environment main context is appropriate for view work; any separate worker context must respect its own isolation. [ModelContainer documentation](https://developer.apple.com/documentation/swiftdata/modelcontainer).

Acceptance: failure followed by an unrelated save has deliberate semantics; retry/relaunch cannot duplicate a run; interrupted workouts recover without silently resuming trainer load; settings/palette save failures are visible.

### A05 — Give phone/Watch health collection an explicit session lifecycle

Evidence: [HealthManager.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Managers/HealthManager.swift), authorization (31), start/stop monitoring (48), Watch receive callback (119); [WatchWorkoutManager.swift](/Users/jasonmorrow/workspace/EzErg/EzErgWatch/WatchWorkoutManager.swift), authorization/start/stop; [WatchWorkoutHeartRateSource.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Managers/WatchWorkoutHeartRateSource.swift).

An authorization completion can start monitoring after the phone workout has stopped. Query generations protect some query callbacks, but do not gate authorization completion or Watch messages. Calling startMonitoring first sends stop, then start. Watch commands are dropped when unreachable, have no acknowledgements, and are not reconciled when connectivity returns. Watch stop changes the local flag before the session ends; an old ended callback can affect a newly started session. Builder collection is never explicitly ended and finished/discarded. A second Watch implementation remains under the iPhone source tree behind conditional compilation.

Recommendation: separate permission request status, requested collection state, and actual source availability. Gate every callback by run ID/generation; cancel or ignore late authorization/query results. Make start/pause/end idempotent across both devices and reconcile actual state on reconnection. Consolidate the Watch implementation. Prefer evaluating Apple's mirrored-workout architecture for shared session state; a custom WatchConnectivity transport is viable only with explicit identity, acknowledgement, recovery, and timestamp semantics. Keep HR optional. Apple notes phone `sendMessage` does not wake the Watch app and provides a mirrored-workout sample. [Messaging](https://developer.apple.com/documentation/watchconnectivity/wcsession/sendmessage(_:replyhandler:errorhandler:)), [multidevice workouts](https://developer.apple.com/documentation/healthkit/building-a-multidevice-workout-app).

Acceptance: stop during permission request; reconnect after missed start/stop; pause on phone; start a new Watch session before old callbacks arrive; late/future-dated HR is ignored; end collection with an explicit save/discard policy. Run on the paired iPhone/Watch.

### A06 — Make migration backup completion verifiable

Evidence: [StoreLoader.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Managers/StoreLoader.swift), `schemaVersion` (8), container creation (28), backup (49); [StoreLoaderTests.swift](/Users/jasonmorrow/workspace/EzErg/EzErgTests/StoreLoaderTests.swift).

The numeric version in UserDefaults is an application marker, not a SwiftData versioned schema. Automatic migrations may handle compatible changes, but prior-model fixtures are absent. Backup creates its final directory before copying and treats directory existence as success. If a copy fails partway, the next launch skips the incomplete backup and proceeds to open/migrate the store.

Recommendation: copy into a temporary sibling directory, verify the expected files, then atomically publish a completed backup/manifest. Keep the previous good backup until replacement succeeds. Use `VersionedSchema`/`SchemaMigrationPlan` when tracking schema evolution requires explicit stages, and test every supported stored format. Backups alone do not prove migration compatibility. [SchemaMigrationPlan documentation](https://developer.apple.com/documentation/swiftdata/schemamigrationplan).

Acceptance: inject failure after each copy step; retry cannot accept an incomplete backup; open real prior-version stores and check records, relationships, target blobs, and restored backups.

## P2 findings

### A07 — Make observation, composition, and navigation ownership explicit

[HomeView.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Features/Home/HomeView.swift) stores `TrainerManager` as a plain `let` despite rendering its published properties. It has no direct observation dependency and relies on incidental parent updates. Use `@ObservedObject` for existing Combine models; adopting `@Observable` can be incremental, not a prerequisite. Apple recommends observing observable inputs explicitly. [ObservedObject documentation](https://developer.apple.com/documentation/swiftui/observedobject).

[AppRootView.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/App/AppRootView.swift) eagerly creates a trainer in its initializer before passing it to StateObject. Recreating the view value can construct throwaway Bluetooth/Watch services. Use one lazily owned dependency container at the app/scene composition root with explicit start/stop. [BuilderView.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Features/Builder/BuilderView.swift) owns a NavigationStack even when pushed inside Home's stack. Separate the editor content from its top-level navigation wrapper. Keep active-session navigation available independently of connection status.

Acceptance: connection updates render without unrelated state changes; view recreation does not instantiate new hardware services; active-session reentry and nested editor Back behavior work across tabs.

### A08 — Add invalidation to paginated History

[HistoryView.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Features/History/HistoryView.swift:43) loads only when its cached array is empty. Once populated, a later session save does not trigger refresh. Offset pagination can duplicate/skip entries when newer rows are inserted between pages.

Recommendation: use repository change events or a revision query to invalidate pages and trends; add refresh UI and a stable date-plus-ID cursor/tie-breaker for paging. A custom paginated query is reasonable, but it needs an explicit update contract.

Acceptance: save a workout after visiting History, return, and see it once with updated trends; insert between page loads without missing/duplicating rows.

### A09 — Give graphs explicit data semantics and bounded rendering work

[WorkoutView.swift](/Users/jasonmorrow/workspace/EzErg/EzErg/Features/Workout/WorkoutView.swift:415) sorts samples and builds a per-second target array during body evaluation. Quadratic scans from the old audit are gone, but work is still O(duration + N log N) per preparation, repeated amid 4 Hz engine updates. No device performance measurement establishes a hitch yet. The graph also replaces absent live power with the last saved reading and removes missing points before drawing a connected path. A valid zero target is treated as absent. History likewise needs separate series/gap semantics.

Recommendation: prepare a value graph model only when inputs change, preserve gaps, represent live availability explicitly, and distinguish zero from missing. Use an event-based target path and bounded display sampling while retaining full raw data. Profile on the iPhone 13 Pro Max before adding workers/caches. Audit Dynamic Type, VoiceOver descriptions for custom paths, touch targets, and large text layout; these remain unverified. [Apple performance guidance](https://developer.apple.com/documentation/swiftui/performance-analysis).

Acceptance: 60-minute trace with responsive controls; no invented line across a disconnect; zero target remains zero; chart data has an accessible summary.

### A10 — Test the orchestration boundaries and pin a reproducible build environment

Existing tests cover useful engine calculations/progression, queue ordering, parser basics, validation, and persistence injection. The coordinator still constructs concrete HealthManager/TrainerManager dependencies and directly invokes UIApplication, audio, and haptics. There are no coordinator lifecycle, Watch lifecycle, or real schema-migration tests. Queue timeouts use real sleeps. The workflow hardcodes one simulator/runtime without selecting/asserting the Xcode installation.

Recommendation: inject narrow trainer, HR source, session repository, clock/scheduler, and device-effects interfaces into the coordinator. Add fakes only at those external boundaries. Keep presentation state on MainActor; add worker isolation for measured heavy work and transfer value snapshots, not live SwiftData models. Make the intended Swift concurrency checking/toolchain explicit and validate delegate crossings before moving to Swift 6 language mode. CI should select a supported Xcode/runtime, report versions/destinations, preserve xcresult output, compile the Watch target, and test the oldest supported iOS alongside the normal development runtime when available. Review [CI](/Users/jasonmorrow/workspace/EzErg/.github/workflows) and [device checks](/Users/jasonmorrow/workspace/EzErg/DEVICE_VALIDATION.md) together.

Acceptance: deterministic lifecycle/timeout tests without hardware or real sleeps; CI results distinguish compile failures, simulator setup failures, and test failures; a separate physical H3/Watch run remains required.

## Recommended target structure and order

Keep one app target and the Watch companion initially. Logical boundaries are sufficient; extract a package only if the pure domain code benefits from independent builds/tests.

```mermaid
flowchart TD
  Root[App dependencies] --> Session[MainActor session coordinator]
  Views[SwiftUI screens] --> Session
  Session --> Engine[Deterministic engine and value plan]
  Session --> Trainer[Trainer service with acknowledged commands]
  Session --> HR[Optional heart-rate source]
  Session --> Repository[Session repository and recovery checkpoints]
  Session --> Effects[Idle timer and workout cues]
  Repository --> Store[SwiftData models and migrations]
  Trainer --> BLE[CoreBluetooth adapter]
  HR --> Watch[Watch workout session]
  Repository --> History[History query updates]
```

The engine owns progression math; the coordinator owns a run and its side effects; the trainer owns protocol/connection state; the repository owns durable commit/recovery; SwiftUI owns interaction and presentation. Prefer a small number of well-defined interfaces over a generic service locator or broad manager protocol.

1. Fix A01 and A02 first: terminal invariants and acknowledged physical control.
2. Introduce the immutable plan/result boundary (A03), then transactional recovery and verified migrations (A04/A06).
3. Repair phone/Watch lifecycle (A05) through the coordinator interfaces, keeping optional HR non-blocking.
4. Complete observation/navigation and History invalidation (A07/A08), then profile and refine graph semantics (A09).
5. Add the A10 regression harness alongside each change, rather than deferring tests to the end.

No runtime, hardware, performance, accessibility, or migration pass is claimed by this audit. Those checks are explicit acceptance work above. No version bump is required for this documentation-only change.
