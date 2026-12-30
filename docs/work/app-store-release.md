# App Store release preparation

Outcome and scope: make EzErg submittable to the App Store. Stage reached: source preparation. No archive, upload, or submission has been made.

Candidate: branch `release-prep`, version 1.0.15 (16) for phone and Watch. iPhone only, iOS 18.6+, watchOS 11+.

## Changes in this candidate

- Added the iOS privacy manifest: UserDefaults (CA92.1) and system uptime (35F9.1). No tracking or collected data.
- Declared no non-exempt encryption; the source uses none.
- Added the Watch `workout-processing` background mode, which Apple requires for workout sessions.
- The Watch now saves its workout to Apple Health when it stops. Previously it asked for write permission but discarded the workout.
- Restarting phone heart-rate polling no longer stops a running Watch workout. Heart rate does not start if the workout ended while the permission sheet was open.
- Moved the version badge off every screen into Settings; added Health disclosure and a privacy policy link.
- Home observes the trainer directly, and a workout's navigation no longer depends on the preset list that disappears on disconnect.
- History refreshes after later workouts; the detail chart draws actual and target power as separate lines.
- Limited v1 to iPhone, matching SPEC.md. iPad support can be added later.
- Fixed an iOS 18 crash when manager objects are released, which could affect saving or deleting a custom workout (see BUILD_SPEC.md, "Class deinitializers").
- Corrected a trainer parser test whose packet omitted the speed field that FTMS requires. The parser was right.
- Removed the unused HealthKit background-delivery entitlement.

## Verification (2026-12-30, Xcode 27.3 / 27C47)

| Check | Result |
| --- | --- |
| Unsigned Release build, phone + Watch, generic iOS device | passed |
| XCTest target compiles | passed |
| Bundle inspection: manifest, background mode, versions, usage text | passed |
| XCTest execution on GitHub simulators | see the checks on [PR #1](https://github.com/jsnm/EzErg/pull/1): six iPhones, iOS 18.6, 26.5, and 27.2 |
| XCTest execution on this Mac | blocked: CoreSimulator 1174.21.0 is older than Xcode needs (1215.3.0) |
| UI check of changed screens | not run (same blocker) |
| Signed archive / validation | not run: only an Apple Development identity and no profiles on this Mac |
| Physical iPhone, H3, and Watch checks | pending; see DEVICE_VALIDATION.md |

Extra device checks for this candidate: Watch heart rate continues with the wrist down; stopping saves exactly one indoor cycling workout in Health; losing the trainer mid-workout keeps the workout screen open.

## Draft App Store listing

- **Name:** EzErg
- **Subtitle:** Simple smart trainer workouts
- **Category:** Health & Fitness
- **Keywords:** erg,smart trainer,indoor cycling,ftp,intervals,bike,power,watts,ftms,cadence
- **Support URL:** https://github.com/jsnm/EzErg/issues
- **Privacy policy URL:** https://github.com/jsnm/EzErg/blob/main/PRIVACY.md (live only after merge to main)
- **App privacy answer supported by the source:** Data Not Collected
- **Description:**

  > EzErg runs interval workouts on your Bluetooth smart trainer. Connect, choose a workout, and ride: EzErg sets the resistance for each interval.
  >
  > • Six built-in workouts, from recovery spins to threshold intervals
  > • Build your own workout in 30-second blocks
  > • Targets scale to your FTP, with intensity changes and watt override as you ride
  > • Optional live heart rate from Apple Watch
  > • Workout history with power, heart rate, and 30-day trends
  >
  > No account. Your workout data stays on your devices.
  >
  > Requires a smart trainer that supports Bluetooth FTMS control. Designed for the Saris H3. Keep the app open during workouts.

## Draft review notes

> EzErg controls a Bluetooth FTMS smart trainer, so starting a workout requires that hardware. The demo video at [ADD LINK] shows a physical iPhone connecting to a Saris H3, running a workout, pausing, stopping, and viewing the result. Builder, History, and Settings are usable without a trainer. Apple Watch and Health access are optional; heart rate is read for display and history, and the Watch app saves an indoor cycling workout to Apple Health. There is no login.

## Remaining work

1. Repair Xcode components, then check the changed screens.
2. Complete the physical checks on this build.
3. Record the demo video; capture iPhone and Watch screenshots.
4. Create the App Store Connect record; answer age rating, privacy, and export questions.
5. Signed archive, then TestFlight, then App Review.

Known non-blocking defect: tapping a palette value in Builder changes only the first block.
