---
name: ezerg-release
description: Prepare or assess an EzErg release candidate and, when authorized, progress through signed archive, TestFlight, App Review, and public release. Use for release readiness or distribution requests, not routine feature development.
---

# Prepare and release EzErg

This is a future release workflow, not evidence that the current app is ready. Read AGENTS.md, the candidate's verification record, and relevant open architecture/device findings. Preparation is distinct from external publication.

## Establish the requested stage

Identify whether the user wants a readiness report, local archive, TestFlight distribution, review submission, or public release. Carry forward explicit authorization and preferences; do not ask again for the same authorized action. If authorization for an external mutation is missing, first prepare the concrete candidate and reviewable metadata, then ask for that specific action. An upload request does not by itself authorize invitations, review submission, or public release.

## Prepare a candidate dossier

Record source revision and clean/dirty state, version/build for phone/Watch, supported OS versions, release notes, acceptance evidence, and remaining blockers. A distributable candidate should be reproducible from its recorded source. Treat an unidentified dirty tree as a reproducibility blocker, not permission to commit someone else's work.

Use ezerg-verify when available, or its verification matrix in this repo, to confirm automated checks and applicable physical checks. Required failures, missing migration evidence for changed schemas, and unverified trainer behavior block readiness. Record consciously deferred noncritical items explicitly; never relabel missing evidence as passed.

Before any actual submission, consult current official Apple guidance for SDK/Xcode requirements, archive/signing, metadata/screenshots, privacy disclosures, applicable required-reason APIs, HealthKit usage descriptions, export compliance, and review requirements. Determine what applies from the app's actual behavior and dependencies. Do not hardcode changing store rules or invent account/legal answers. Start with:

- [Uploading builds](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/)
- [TestFlight](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/)
- [Submitting an app](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app)
- [App Store submission preparation](https://developer.apple.com/app-store/submitting/)

Keep credentials in the approved credential mechanism; never write tokens/signing secrets to repository files or reports. Inspect existing signing/entitlements and account configuration without silently replacing them.

## Progress one stage at a time

1. **Archive:** Build a signed Release archive using the selected toolchain and actual scheme. Validate the archive, phone/Watch bundle relationships, entitlements, version/build, and expected symbols. Preserve archive identity and validation output. Never claim a simulator build is a release archive.
2. **TestFlight:** For an authorized upload, confirm bundle identity and build-number uniqueness, upload, and verify server processing. Upload success is not processing success or tester availability. Assign groups/invite testers only within the authorized scope. Record feedback, crashes, and required device scenarios against this build.
3. **App Review:** Prepare accurate metadata, screenshots, privacy information, and review notes explaining trainer/Watch requirements. Verify the selected processed build and release method before an authorized submission. Record the resulting server state; submitted does not mean approved.
4. **Public release:** Use the authorized release method and candidate. Verify actual availability and retain a monitoring owner/checklist for crashes, workout completion/save failures, trainer problems, and feedback. Fixes return to plan → execute → verify with a new candidate.

For a failed or ambiguous external action, inspect server state before retrying. Stop if the outcome cannot be reconciled; do not risk duplicate submissions or broader distribution. A source change after verification invalidates the affected evidence; do not swap builds under an existing approval.

Plan recovery as stopping further rollout/distribution where available and preparing a tested replacement. Do not promise an instant App Store binary rollback or attempt a destructive database downgrade.

Deliver a stage-specific result: candidate identity, evidence, blockers, external actions actually taken, observed server state, and the next authorized step. A readiness report may end with blockers; it must not initiate distribution.
