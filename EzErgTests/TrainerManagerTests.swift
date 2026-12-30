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

  func testRejectedResponseClearsQueueAndReportsFailure() {
    let queue = FTMSControlQueue()
    var failure: String?
    queue.onWrite = { _ in }
    queue.onFailure = { failure = $0 }
    queue.enqueue(opcode: 0x07)
    queue.enqueue(opcode: 0x08, parameters: [2])
    queue.handleResponse(Data([0x80, 0x07, 0x04]))
    XCTAssertNotNil(failure)
    XCTAssertNil(queue.inFlight)
    XCTAssertTrue(queue.pending.isEmpty)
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
