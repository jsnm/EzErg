---
name: ezerg-verify
description: Verify EzErg app, Watch, test, configuration, or CI changes with checks matched to the affected behavior; diagnose Xcode blockers and record honest build, test, and device evidence. Use during implementation or a requested verification pass.
---

# Verify EzErg changes

Read the repository's AGENTS.md and the task's acceptance checks. Establish the final code/diff being verified. Scale the checks to the change; use existing results only if their code/environment still match. For a verification-only request, investigate failures and report them; fix within the user's authorized scope.

## Select checks before running them

| Changed boundary | Required evidence for that behavior |
| --- | --- |
| Engine / coordinator | Deterministic progression, delayed wakeup, pause at completion, duplicate end, active intensity/override, rejected start, side-effect ordering |
| FTMS / BLE | Packet truncation/flags, serialized acknowledgements, failure/timeout, stale callbacks, disconnect/reacquisition; H3 resistance and recovery checks |
| Storage / models | Injected read/write failure, retry identity, atomic result, sample round-trip/order; prior-store migration/restore when schema changes |
| Health / Watch | Optional permissions/no data, stale and late callbacks, start/pause/end/reconnect; compile companion and validate paired devices |
| SwiftUI / navigation | Relevant build, visible states, Back/tab reentry, large text and VoiceOver; screenshots from actual execution |
| Graph / performance | Data gaps and zero semantics; representative long-session profile when performance changes |
| Build / CI | Relevant targets compile with intended toolchain; shared tests execute on an eligible runtime |

Choose affected rows and acceptance cases, not every row for every edit. Add/maintain meaningful tests for changed critical behavior. Avoid real-time sleeps where a clock/scheduler can be injected. Reuse the existing XCTest target.

## Establish the environment

Inspect the scheme/build settings and, when needed, run:

```sh
xcodebuild -version
xcodebuild -scheme EzErg -showdestinations
```

Select an actually available destination compatible with the target minimum. Record Xcode, SDK/runtime, destination, configuration, and version/build. Do not download runtimes, reset simulators, alter signing, or switch Xcode globally as an incidental test step. Diagnose the missing prerequisite first; use the applicable permission mechanism for a required repair.

Run targeted regression tests first, then the shared suite for substantive app changes once the targeted checks pass. A targeted invocation can use:

```sh
xcodebuild -scheme EzErg -destination 'platform=iOS Simulator,id=<selected-UUID>' -only-testing:EzErgTests/<RelevantTests> -resultBundlePath <new-artifact-path>.xcresult test
```

Replace placeholders with observed values. Choose a new result path because xcodebuild will not overwrite an existing bundle. Preserve exit codes if piping output. Save useful logs/results under ignored `build/` or temporary storage; record durable CI links when available. Do not store private health data in logs.

Compile the Watch target when it or shared interfaces change; inspect the actual scheme/target rather than inventing one. An unsigned build can check compilation, but says nothing about signing/distribution. A generic destination or build-for-testing does not establish a test pass. A parser-only check does not establish compilation.

## Diagnose and close the loop

Classify failure as source/compiler, assertion, test-host launch, runtime/destination, signing, permissions, or toolchain installation. Preserve the first actionable error. Repair source regressions, rerun the affected checks, then review the final diff. Do not treat infrastructure failure as evidence that code passed or failed its assertions. Retry unchanged infrastructure only after a relevant condition changes.

Use DEVICE_VALIDATION.md for applicable physical checks. Record actual tester, build/code identity, device/OS, H3 firmware or Watch version, steps, and observed result. Pending manual checks remain pending; provide a short executable checklist to the user without stalling unrelated work.

Report per check: **passed / failed / blocked / not run**, command or manual steps, code identity, environment, evidence, and next action. Reopen the plan when a failure disproves an assumption. Stop broadening verification once the acceptance checks and required suite pass unless new evidence justifies more work.
