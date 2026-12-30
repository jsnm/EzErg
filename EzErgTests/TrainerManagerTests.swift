import XCTest
@testable import EzErg

@MainActor
final class TrainerManagerTests: XCTestCase {
  func testControlQueueSerializesAndCoalescesTargets() {
    let queue = FTMSControlQueue()
    var writes: [Data] = []
    queue.onWrite = { writes.append($0) }
    queue.enqueue(opcode: 0x00)
    queue.enqueue(opcode: 0x05, parameters: [100, 0], coalesceTarget: true)
    queue.enqueue(opcode: 0x05, parameters: [120, 0], coalesceTarget: true)
    XCTAssertEqual(writes, [Data([0x00])])
    queue.handleResponse(Data([0x80, 0x00, 0x01]))
    XCTAssertEqual(writes, [Data([0x00]), Data([0x05, 120, 0])])
  }

  func testRefusedControlClearsQueueAndReportsFailure() {
    let queue = FTMSControlQueue()
    var failure: String?
    queue.onWrite = { _ in }
    queue.onFailure = { failure = $0 }
    queue.enqueue(opcode: 0x00)
    queue.enqueue(opcode: 0x08, parameters: [2])
    queue.handleResponse(Data([0x80, 0x00, 0x04]))
    XCTAssertNotNil(failure)
    XCTAssertNil(queue.inFlight)
    XCTAssertTrue(queue.pending.isEmpty)
  }

  /// A manager whose writes are captured and whose trainer has granted control, without Bluetooth.
  private func makeReadyTrainer(writes: @escaping (Data) -> Void) -> TrainerManager {
    let trainer = TrainerManager()
    trainer.queue.onWrite = writes
    grantControl(trainer)
    return trainer
  }

  private func grantControl(_ trainer: TrainerManager) {
    trainer.queue.enqueue(opcode: 0x00)
    trainer.queue.handleResponse(Data([0x80, 0x00, 0x01]))
  }

  func testCommandsWhileNotReadyWaitForControlInsteadOfBlockingIt() {
    let trainer = TrainerManager()
    var writes: [Data] = []
    trainer.queue.onWrite = { writes.append($0) }

    trainer.startOrResumeWorkout()
    trainer.setTargetWatts(150)
    trainer.setTargetWatts(200)

    XCTAssertTrue(writes.isEmpty)
    XCTAssertNil(trainer.queue.inFlight)
    XCTAssertNil(trainer.errorMessage)

    grantControl(trainer)
    trainer.queue.handleResponse(Data([0x80, 0x07, 0x01]))
    XCTAssertTrue(trainer.isReady)
    XCTAssertEqual(writes, [Data([0x00]), Data([0x07]), Data([0x05, 200, 0])])
  }

  func testStopWhileNotReadyIsSentOnceControlReturns() {
    let trainer = TrainerManager()
    var writes: [Data] = []
    trainer.queue.onWrite = { writes.append($0) }
    trainer.startOrResumeWorkout()
    trainer.setTargetWatts(200)
    trainer.stopWorkout()
    grantControl(trainer)
    XCTAssertEqual(writes, [Data([0x00]), Data([0x08, 0x01])])
  }

  func testRejectedTargetWarnsAndKeepsTheConnection() {
    var writes: [Data] = []
    let trainer = makeReadyTrainer { writes.append($0) }
    trainer.setTargetWatts(2_000)
    trainer.queue.handleResponse(Data([0x80, 0x05, 0x03]))
    XCTAssertTrue(trainer.isReady)
    XCTAssertEqual(trainer.commandWarning?.contains("2000 watts"), true)

    trainer.setTargetWatts(200)
    XCTAssertEqual(writes.last, Data([0x05, 200, 0]))
    trainer.queue.handleResponse(Data([0x80, 0x05, 0x01]))
    XCTAssertNil(trainer.commandWarning)
  }

  func testStopLostInADropoutIsSentAgain() {
    var writes: [Data] = []
    let trainer = makeReadyTrainer { writes.append($0) }
    trainer.startOrResumeWorkout()
    trainer.queue.handleResponse(Data([0x80, 0x07, 0x01]))
    trainer.pauseWorkout()
    trainer.stopWorkout()
    // Only the pause is answered before the link drops.
    trainer.queue.handleResponse(Data([0x80, 0x08, 0x01]))
    trainer.queue.reset()
    writes = []
    grantControl(trainer)
    XCTAssertEqual(writes, [Data([0x00]), Data([0x08, 0x01])])

    trainer.queue.handleResponse(Data([0x80, 0x08, 0x01]))
    writes = []
    grantControl(trainer)
    XCTAssertEqual(writes, [Data([0x00])])
  }

  func testRepeatedControlLossRecoversButRefusalInARowReportsAProblem() {
    let trainer = makeReadyTrainer { _ in }
    trainer.startOrResumeWorkout()
    trainer.queue.handleResponse(Data([0x80, 0x07, 0x01]))
    trainer.setTargetWatts(200)
    func loseAndRegainControl() {
      trainer.queue.handleResponse(Data([0x80, 0x05, 0x05]))
      trainer.queue.handleResponse(Data([0x80, 0x00, 0x01]))
      trainer.queue.handleResponse(Data([0x80, 0x07, 0x01]))
    }
    for _ in 0..<6 {
      loseAndRegainControl()
      trainer.queue.handleResponse(Data([0x80, 0x05, 0x01]))
      XCTAssertTrue(trainer.isReady)
      trainer.setTargetWatts(200)
    }
    for _ in 0..<3 { loseAndRegainControl() }
    XCTAssertTrue(trainer.isReady)
    trainer.queue.handleResponse(Data([0x80, 0x05, 0x05]))
    XCTAssertEqual(trainer.connectionState, .error)
    XCTAssertEqual(trainer.connectionState.workoutNotice?.canRetry, true)
  }

  func testLostControlIsRequestedAgainAndTheTargetResent() {
    var writes: [Data] = []
    let trainer = makeReadyTrainer { writes.append($0) }
    trainer.startOrResumeWorkout()
    trainer.queue.handleResponse(Data([0x80, 0x07, 0x01]))
    trainer.setTargetWatts(200)
    writes = []
    trainer.queue.handleResponse(Data([0x80, 0x05, 0x05]))
    trainer.queue.handleResponse(Data([0x80, 0x00, 0x01]))
    trainer.queue.handleResponse(Data([0x80, 0x07, 0x01]))
    XCTAssertEqual(writes, [Data([0x00]), Data([0x07]), Data([0x05, 200, 0])])
    XCTAssertTrue(trainer.isReady)
  }

  func testWorkoutNoticeAppearsUnlessReadyAndOffersRetryOnlyWhenIdle() {
    typealias State = TrainerManager.ConnectionState
    XCTAssertNil(State.ready.workoutNotice)
    for state in [State.reconnecting, .connecting, .discovering, .acquiringControl] {
      XCTAssertEqual(state.workoutNotice?.isReconnecting, true)
      XCTAssertEqual(state.workoutNotice?.canRetry, false)
    }
    for state in [State.disconnected, .error] {
      XCTAssertEqual(state.workoutNotice?.isReconnecting, false)
      XCTAssertEqual(state.workoutNotice?.canRetry, true)
    }
    XCTAssertEqual(State.poweredOff.workoutNotice?.canRetry, false)
  }

  func testIndoorBikeParserPublishesOnlyCompletePackets() {
    // Flag bit 0 is clear, so FTMS puts instantaneous speed before cadence and power.
    let valid = Data([0x44, 0x00, 0x00, 0x00, 0xB4, 0x00, 0xFA, 0x00])
    let withoutSpeed = Data([0x45, 0x00, 0xB4, 0x00, 0xFA, 0x00])
    XCTAssertEqual(IndoorBikeMeasurement.parse(withoutSpeed), IndoorBikeMeasurement(powerWatts: 250, cadenceRpm: 90))
    XCTAssertEqual(IndoorBikeMeasurement.parse(valid), IndoorBikeMeasurement(powerWatts: 250, cadenceRpm: 90))
    XCTAssertNil(IndoorBikeMeasurement.parse(Data(valid.dropLast())))
    XCTAssertEqual(IndoorBikeMeasurement.parse(Data([0x00, 0x00, 0x00, 0x00])), IndoorBikeMeasurement(powerWatts: nil, cadenceRpm: nil))
  }
}
