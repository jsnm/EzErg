import XCTest
@testable import EzErg

@MainActor
final class WorkoutEngineTests: XCTestCase {
  private final class Trainer: TrainerControlling {
    var isReady = true
    var commands: [String] = []
    func startOrResumeWorkout() { commands.append("start") }
    func pauseWorkout() { commands.append("pause") }
    func stopWorkout() { commands.append("stop") }
    func setTargetWatts(_ watts: Int) { commands.append("target:\(watts)") }
  }

  func testEffectiveTargetsAreRoundedAndBounded() {
    XCTAssertEqual(WorkoutEngine.effectiveTargetWatts(targetValue: 0.8, mode: .percentFtp, ftpWatts: 250, intensityMultiplier: 1.1), 220)
    XCTAssertEqual(WorkoutEngine.effectiveTargetWatts(targetValue: 200, mode: .absoluteWatts, ftpWatts: 250, intensityMultiplier: 0.9), 180)
    XCTAssertEqual(WorkoutEngine.effectiveTargetWatts(targetValue: .infinity, mode: .absoluteWatts, ftpWatts: 250, intensityMultiplier: 1), 0)
    XCTAssertEqual(WorkoutEngine.effectiveTargetWatts(targetValue: 9_000, mode: .absoluteWatts, ftpWatts: 250, intensityMultiplier: 1), 2_000)
  }

  func testDelayedWakeupUsesMonotonicElapsedTimeAndExactBoundary() {
    var clock = 100.0
    let trainer = Trainer()
    let engine = WorkoutEngine(trainerManager: trainer, now: { clock })
    let template = WorkoutTemplate(name: "Test", blockSizeSeconds: 30, durationSeconds: 60, targetMode: .percentFtp, targets: [0.5, 1])
    XCTAssertTrue(engine.start(template: template, ftpWatts: 200, intensity: 1))
    clock += 30.4
    engine.refresh()
    XCTAssertEqual(engine.elapsedSeconds, 30)
    XCTAssertEqual(engine.currentBlockIndex, 1)
    XCTAssertEqual(engine.currentTargetWatts, 200)
    XCTAssertLessThanOrEqual(engine.samples.count, 2)
  }

  func testPauseResumeExcludesPausedTimeAndDoesNotSendPausedIntensity() {
    var clock = 0.0
    let trainer = Trainer()
    let engine = WorkoutEngine(trainerManager: trainer, now: { clock })
    let template = WorkoutTemplate(name: "Test", durationSeconds: 60, targetMode: .percentFtp, targets: [0.5, 0.5])
    XCTAssertTrue(engine.start(template: template, ftpWatts: 200, intensity: 1))
    clock = 10.25
    engine.pause()
    let count = trainer.commands.count
    engine.updateIntensity(1.1)
    XCTAssertEqual(trainer.commands.count, count)
    clock = 90
    engine.resume()
    clock = 94.75
    engine.refresh()
    XCTAssertEqual(engine.elapsedSeconds, 15)
    XCTAssertEqual(engine.currentTargetWatts, 110)
  }

  func testCompletionAndOverrideTrainerCommands() {
    var clock = 0.0
    let trainer = Trainer()
    let engine = WorkoutEngine(trainerManager: trainer, now: { clock })
    let template = WorkoutTemplate(name: "Short", blockSizeSeconds: 1, durationSeconds: 1, targetMode: .absoluteWatts, targets: [150])
    XCTAssertTrue(engine.start(template: template, ftpWatts: 250, intensity: 1))
    engine.setOverrideWatts(275)
    XCTAssertEqual(engine.currentTargetWatts, 275)
    engine.setOverrideWatts(nil)
    XCTAssertEqual(engine.currentTargetWatts, 150)
    clock = 1
    engine.refresh()
    XCTAssertEqual(engine.state, .completed)
    XCTAssertEqual(trainer.commands.last, "stop")
  }

  func testPauseAtDurationBoundaryPreservesCompletedState() {
    var clock = 0.0
    let trainer = Trainer()
    let engine = WorkoutEngine(trainerManager: trainer, now: { clock })
    let template = WorkoutTemplate(name: "Short", blockSizeSeconds: 1, durationSeconds: 1, targetMode: .absoluteWatts, targets: [150])
    XCTAssertTrue(engine.start(template: template, ftpWatts: 250, intensity: 1))

    clock = 1
    engine.pause()

    XCTAssertEqual(engine.state, .completed)
    XCTAssertEqual(trainer.commands.filter { $0 == "stop" }.count, 1)
    XCTAssertFalse(trainer.commands.contains("pause"))
  }

  func testStopAtDurationBoundaryPreservesCompletedStateAndEmitsOnce() {
    var clock = 0.0
    let trainer = Trainer()
    let engine = WorkoutEngine(trainerManager: trainer, now: { clock })
    let template = WorkoutTemplate(name: "Short", blockSizeSeconds: 1, durationSeconds: 1, targetMode: .absoluteWatts, targets: [150])
    var terminalEvents: [WorkoutEngine.TerminalEvent] = []
    engine.onEnded = { event in
      XCTAssertEqual(trainer.commands.last, "stop")
      terminalEvents.append(event)
    }
    XCTAssertTrue(engine.start(template: template, ftpWatts: 250, intensity: 1))

    clock = 1
    engine.stop()
    engine.stop()

    XCTAssertEqual(engine.state, .completed)
    XCTAssertEqual(terminalEvents.count, 1)
    XCTAssertEqual(terminalEvents.first?.status, .completed)
    XCTAssertEqual(terminalEvents.first?.endedAt, engine.endedAt)
  }

  func testSecondStartWhileActiveIsRejectedWithoutChangingRun() {
    let trainer = Trainer()
    let engine = WorkoutEngine(trainerManager: trainer)
    let first = WorkoutTemplate(name: "First", durationSeconds: 30, targetMode: .absoluteWatts, targets: [150])
    let second = WorkoutTemplate(name: "Second", durationSeconds: 30, targetMode: .absoluteWatts, targets: [250])
    XCTAssertTrue(engine.start(template: first, ftpWatts: 250, intensity: 1))

    XCTAssertFalse(engine.start(template: second, ftpWatts: 250, intensity: 1))

    XCTAssertEqual(engine.activeTemplate?.id, first.id)
    XCTAssertEqual(engine.currentTargetWatts, 150)
    XCTAssertEqual(trainer.commands.filter { $0 == "start" }.count, 1)
  }

  func testCuesOnlyWhenEffortChangesOrWorkoutEnds() {
    var clock = 0.0
    var countdowns: [Int] = []
    var blocks: [Int] = []
    let engine = WorkoutEngine(now: { clock })
    engine.onEvent = { event in
      if case .countdown = event { countdowns.append(engine.elapsedSeconds) }
      if case .blockChanged(let index) = event { blocks.append(index) }
    }
    let template = WorkoutTemplate(name: "Test", durationSeconds: 120, targetMode: .percentFtp, targets: [0.5, 0.5, 1, 1])
    XCTAssertTrue(engine.start(template: template, ftpWatts: 200, intensity: 1))
    for second in 1...120 { clock = Double(second); engine.refresh() }
    XCTAssertEqual(countdowns, [57, 58, 59, 117, 118, 119])
    XCTAssertEqual(blocks, [0, 2])
  }

  func testResetClearsFinishedRunButNotActiveRun() {
    var clock = 0.0
    let engine = WorkoutEngine(now: { clock })
    let template = WorkoutTemplate(name: "Test", durationSeconds: 30, targetMode: .absoluteWatts, targets: [150])
    XCTAssertTrue(engine.start(template: template, ftpWatts: 200, intensity: 1))
    clock = 5
    engine.refresh()
    engine.reset()
    XCTAssertEqual(engine.state, .running)
    XCTAssertEqual(engine.elapsedSeconds, 5)
    engine.stop()
    engine.reset()
    XCTAssertEqual(engine.state, .idle)
    XCTAssertEqual(engine.elapsedSeconds, 0)
    XCTAssertTrue(engine.samples.isEmpty)
    XCTAssertNil(engine.startedAt)
    XCTAssertTrue(engine.start(template: template, ftpWatts: 200, intensity: 1))
    engine.stop()
  }

  func testInvalidTemplateCannotStart() {
    let trainer = Trainer()
    let engine = WorkoutEngine(trainerManager: trainer)
    let template = WorkoutTemplate(name: "Bad", durationSeconds: 60, targetMode: .percentFtp, targets: [])
    XCTAssertFalse(engine.start(template: template, ftpWatts: 250, intensity: 1))
  }
}
