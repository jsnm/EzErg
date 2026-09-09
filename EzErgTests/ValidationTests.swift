import XCTest
@testable import EzErg

@MainActor
final class ValidationTests: XCTestCase {
  func testTemplateCoverageAndCorruptTargetsAreRejected() {
    let incomplete = WorkoutTemplate(name: "Bad", durationSeconds: 60, targetMode: .percentFtp, targets: [0.7])
    XCTAssertNotNil(incomplete.validationMessage)
    XCTAssertThrowsError(try TargetDataCoder.decodeValidated(Data("not-json".utf8)))
  }

  func testSummaryIgnoresUnavailablePowerButKeepsMeasuredZero() {
    let gap = WorkoutSample(timestamp: Date(), targetWatts: 100, actualWatts: nil)
    let zero = WorkoutSample(timestamp: Date(), targetWatts: 0, actualWatts: 0)
    let summary = WorkoutSessionCoordinator.buildSummary(from: [gap, zero])
    XCTAssertEqual(summary.avgPower, 0)
    XCTAssertEqual(summary.compliancePercent, 100)
  }
}
