# EzErg development agreement

## Working loop: plan → execute → verify → record

Default to completing the requested outcome autonomously. A short plan is a progress update, not an approval gate. Clarify consequential product ambiguity; use judgment for reversible implementation choices. Respect an explicit brainstorming/planning-only request. Do not expand a bounded task into the whole backlog.

1. **Plan:** Inspect the current tree and relevant requirements before trusting an old task checkbox. Choose one coherent outcome, identify affected boundaries, and write observable acceptance checks before editing. For a small fix, a few sentences in the conversation suffice. For a multi-session feature or architecture change, keep a compact task record with scope, decisions, checks, and next action.
2. **Execute:** Implement the smallest complete slice, including error paths and relevant regression coverage. Preserve unrelated working-tree edits. Keep behavior changes separate from opportunistic cleanup. If evidence changes the approach, update the plan and continue within the authorized outcome.
3. **Verify:** Use `ezerg-verify` for app code, configuration, tests, and CI changes. Review the final diff against the acceptance checks, run the appropriate checks, fix failures, and recheck the affected behavior. Tests must establish behavior or invariants, not mirror implementation. Documentation-only edits need link/consistency checks, not an app build.
4. **Record:** State what changed, what actually passed, what remains unverified, and the next action. Update the relevant task record and changed specifications. Reuse existing evidence for the same code and environment; rerun when edits, failures, or new concerns invalidate it.

When verification is blocked by Xcode, hardware, or an external service, record the exact blocker and continue independent authorized work. Do not repeatedly run the same failing setup command without a changed condition. Never equate parsing, compiling, test execution, hardware validation, and release readiness.

## Status and evidence

Track two dimensions on touched tasks; preserve historical audit records instead of bulk relabeling them:

- **Implementation:** planned / in progress / complete.
- **Verification:** pending / passed / blocked / failed, with checks, date, tested code identity, environment, and evidence paths.

Existing TASKS.md checkboxes mean implementation-complete. Keep that convention and add explicit verification status as items are revisited. A task is fully done only when its acceptance checks pass. If the user defers a check, record the deferral and residual risk; do not call it a pass. An audit finding can reopen a previously implemented task.

For sustained work, use a short record under `docs/work/<task-id>.md` only when it adds durable context:

```text
Outcome and scope:
Acceptance checks:
Plan / decisions:
Implementation status:
Verification: check | code/build | environment | result | evidence
Remaining work / next action:
```

Record a commit identifier when available; for an uncommitted tree use version/build plus a preserved diff or artifact fingerprint and explicitly identify the dirty tree. Existing code changes must not be silently attributed to the current task.

## Repository map and sources of truth

- `EzErg/App/`: composition root, navigation shell, design system.
- `EzErg/Features/`: screen-specific rendering and interaction.
- `EzErg/Managers/`: session coordination, deterministic engine, trainer/health services, repository integration.
- `EzErg/Models/`, `EzErg/Persistence/`: stored models and coding/migration support.
- `EzErgWatch/`: Watch companion. `EzErgTests/`: existing shared XCTest target; extend it.
- `EzErg.xcodeproj/`: targets, build settings, shared scheme.
- `SPEC.md`: intended product behavior. `BUILD_SPEC.md`: technical decisions. Update only when the task changes those decisions.
- `TASKS.md`: delivery backlog. `ARCHITECTURE_AUDIT.md`: architectural findings and recommendations, not proof of current behavior.
- `DEVICE_VALIDATION.md`: physical-device checks; use the relevant subset per change.

## iOS architecture invariants

- SwiftUI, iOS 18.6+, watchOS 11+. Keep deployment targets and docs aligned. Inspect actual Swift/Xcode settings; Swift language mode and compiler version are different.
- Use 2-space Swift indentation, UpperCamelCase types, lowerCamelCase members, and `is`/`has` for booleans.
- Own shared services once at the app/scene root with lazy lifetime management. Observe injected UI dependencies explicitly. Keep transient form/navigation state in views.
- The session coordinator owns a run and its side effects; the engine owns deterministic progression; the trainer owns acknowledged protocol/connection state; the repository owns durable writes and recovery.
- Prefer immutable validated runtime plans/results over live mutable persistence models. Freeze terminal state before notifying observers. Enforce legal transitions in managers, not just disabled buttons.
- Use monotonic elapsed time and injectable clocks. Keep indices/durations bounded; represent sensor gaps distinctly from genuine zero; preserve full raw samples.
- Keep requested, accepted, and measured trainer output distinguishable. Serialize FTMS procedures, parse optional fields defensively, reject stale connection callbacks, and define disconnect/pause/end behavior explicitly.
- Keep HealthKit/Watch optional and non-blocking. Use run identity/generation to reject late callbacks. MainActor protects UI state; move measured heavy work through explicit isolation boundaries using value data.
- Save terminal results atomically and idempotently. Propagate errors and retain retryable data. Never delete a store to recover from an opening error; test migrations against prior formats.
- Prefer native controls, Dynamic Type, and accessible labels. Profile on the iPhone 13 Pro Max before speculative optimization or introducing architectural frameworks.

## Verification and commands

Use [ezerg-verify](.agents/skills/ezerg-verify/SKILL.md) for destination selection, risk-based checks, failure diagnosis, and evidence. Do not assume a named simulator is installed.

```sh
xcodebuild -version
xcodebuild -scheme EzErg -showdestinations
```

After choosing an eligible simulator ID:

```sh
xcodebuild -scheme EzErg -destination 'platform=iOS Simulator,id=<selected-UUID>' test
```

A generic simulator destination supports compilation, not running tests. Keep generated artifacts in ignored build directories or temporary storage. Never bypass a permission failure by disguising the same operation through another tool.

Trainer/HealthKit/Watch changes require applicable physical checks on an iPhone 13 Pro Max, Saris H3, and paired Watch before claiming validated behavior. If hardware is unavailable, hand off implementation with explicit pending device checks and retain that release blocker. A simulator pass alone does not close hardware acceptance criteria.

## Versions, commits, and review

- Every app/code change handed off includes one semantic version bump (PATCH by default) and incremented build number. Align relevant app, Watch, and test configurations. Do not bump once per edit or test retry. Documentation/instruction-only changes do not require an app bump.
- Commit completed task changes before handoff unless the user explicitly requests an uncommitted result or the task is limited to planning or review. Include the task record and verification updates in the same commit when they describe that implementation.
- Use short imperative commit titles. Inspect/stage only intended files; do not bundle unrelated work. Follow the user's requested commit/PR scope.
- PRs describe the resulting behavior, relevant validation, and material limitations. Include UI screenshots when the UI was exercised; do not invent them when unavailable.
- Before handoff, review lifecycle invariants, error/retry paths, data loss, actor boundaries, and whether acceptance evidence matches the final code. Review is distinct from running tests.

## Future deployment

Use [ezerg-release](.agents/skills/ezerg-release/SKILL.md) only for release preparation or distribution work. Ordinary implementation does not authorize upload, tester invitations, App Review submission, or public release. Carry forward explicit authorization already provided; prepare a concrete candidate and evidence before seeking any missing authorization for an external action.

The future progression is verified candidate → signed archive → TestFlight → App Review → controlled release → monitor. Each stage records the exact build and observed outcome. Failed verification returns to the development loop; an App Store release is not automatically reversible.
