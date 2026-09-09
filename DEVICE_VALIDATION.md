# Device validation checklist

Use an iPhone 13 Pro Max on iOS 18.6 or later, a paired Apple Watch on watchOS 11 or later, and a Saris H3 with current firmware. Record the app, OS, watchOS, and trainer firmware versions with the result.

## Trainer and workout lifecycle

- Connect from a cold launch in under 10 seconds and confirm the app reaches **Ready**, not merely BLE connected.
- Start a two-block workout and confirm each acknowledged target changes H3 resistance at the boundary.
- Pause, change intensity while paused, and verify load releases; resume and verify the new target is restored.
- Disconnect power from the H3 during a workout. Confirm displayed power/cadence become unavailable, reconnection is bounded, control is reacquired, and the current target returns only after reacquisition.
- Background and foreground the app, switch tabs, lock the phone, stop early, and allow a run to complete while another tab is selected. Confirm the foreground policy pauses, idle lock is restored afterward, and exactly one session is saved for each run.
- Stop and restart twice from the same workout screen. Confirm two distinct history sessions and no duplicate save.

## Measurements, Watch, and cues

- Test Health access allowed, read data unavailable, and HealthKit unavailable. In every case the workout must start; missing/stale HR must show `--`.
- Start from the phone and from the watch companion. Confirm the watch begins an indoor cycling workout, the phone labels the source **Apple Watch live**, and samples expire within eight seconds when the stream stops.
- Confirm countdown, interval, and completion sound/haptic cues occur once when enabled and remain silent when disabled, including after pause/resume.
- Confirm a real measured 0 W is retained while missing power is excluded from averages and compliance.

## Storage, UI, and performance

- Install over a database from the prior app build. Confirm a versioned store/WAL/SHM backup is made and all history/templates open. Inject an opening failure and confirm Retry appears without deleting either copy.
- Create percent-FTP and absolute-watt templates, resize them, edit palette values, reopen/edit/delete a custom template, and confirm history snapshots remain intact.
- Run a 60-minute seeded session under Instruments. Verify graph drawing work remains bounded by the 3,601-point display timeline, controls remain responsive, and History loads in 50-session pages.
