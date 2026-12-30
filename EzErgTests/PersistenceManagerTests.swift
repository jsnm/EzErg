import XCTest
import SwiftData
@testable import EzErg

final class PersistenceManagerTests: XCTestCase {
  @MainActor
  func testFetchFailurePropagatesAndDoesNotSeedReplacementData() throws {
    let container = try ModelContainer(for: WorkoutTemplate.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = ModelContext(container)
    let persistence = PersistenceManager(context: context, fetchTemplates: { throw CocoaError(.fileReadCorruptFile) })
    XCTAssertThrowsError(try persistence.fetchTemplates())
    XCTAssertThrowsError(try persistence.seedTemplatesIfNeeded())
    XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutTemplate>()), 0)
  }

  @MainActor
  func testFailedSessionSaveRetriesSameSnapshotAndSavesConsecutiveRuns() throws {
    let container = try ModelContainer(
      for: WorkoutSession.self, WorkoutSample.self, WorkoutSummary.self,
      configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    let context = ModelContext(container)
    context.autosaveEnabled = false
    var shouldFail = true
    let persistence = PersistenceManager(context: context, commit: {
      if shouldFail { throw CocoaError(.fileWriteOutOfSpace) }
      try context.save()
    })
    let state = SessionSaveState()
    let firstRunID = UUID()
    let secondRunID = UUID()
    var snapshots = 0
    let makeSession = {
      snapshots += 1
      return WorkoutSession(
        name: "Run \(snapshots)", startedAt: Date(), status: .stopped,
        ftpWatts: 250, intensityMultiplier: 1, durationSeconds: 30,
        targetMode: .percentFtp, targets: [0.7]
      )
    }
    XCTAssertTrue(state.beginRun())
    XCTAssertFalse(state.save(runID: firstRunID, makeSession: makeSession, persist: persistence.saveSession))
    let firstID = try XCTUnwrap(state.pendingSession).id
    XCTAssertFalse(state.didSave)
    XCTAssertNotNil(state.errorMessage)
    XCTAssertFalse(state.beginRun())

    shouldFail = false
    XCTAssertTrue(state.save(runID: firstRunID, makeSession: makeSession, persist: persistence.saveSession))
    XCTAssertTrue(state.save(runID: firstRunID, makeSession: makeSession, persist: persistence.saveSession))
    XCTAssertEqual(snapshots, 1)
    XCTAssertNil(state.errorMessage)
    XCTAssertTrue(state.beginRun())
    XCTAssertTrue(state.save(runID: firstRunID, makeSession: makeSession, persist: persistence.saveSession))
    XCTAssertTrue(state.save(runID: secondRunID, makeSession: makeSession, persist: persistence.saveSession))

    let saved = try ModelContext(container).fetch(FetchDescriptor<WorkoutSession>())
    XCTAssertEqual(saved.count, 2)
    XCTAssertEqual(Set(saved.map(\.id)).count, 2)
    XCTAssertTrue(saved.contains { $0.id == firstID })
  }

  @MainActor
  func testTemplateSaveFailurePropagatesAndRetryDoesNotDuplicate() throws {
    let container = try ModelContainer(
      for: WorkoutTemplate.self,
      configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    let context = ModelContext(container)
    context.autosaveEnabled = false
    var shouldFail = true
    let persistence = PersistenceManager(context: context, commit: {
      if shouldFail { throw CocoaError(.fileWriteOutOfSpace) }
      try context.save()
    })
    let template = WorkoutTemplate(name: "Test", durationSeconds: 30, targetMode: .percentFtp, targets: [0.7])
    XCTAssertThrowsError(try persistence.saveTemplate(template))
    shouldFail = false
    try persistence.saveTemplate(template)
    XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<WorkoutTemplate>()), 1)
  }

  @MainActor
  func testSeedRetryCommitsPendingPresetsWithoutDuplicates() throws {
    let container = try ModelContainer(
      for: WorkoutTemplate.self,
      configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    let context = ModelContext(container)
    context.autosaveEnabled = false
    var shouldFail = true
    let persistence = PersistenceManager(context: context, commit: {
      if shouldFail { throw CocoaError(.fileWriteOutOfSpace) }
      try context.save()
    })
    XCTAssertThrowsError(try persistence.seedTemplatesIfNeeded())
    shouldFail = false
    try persistence.seedTemplatesIfNeeded()
    try persistence.seedTemplatesIfNeeded()
    XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<WorkoutTemplate>()), 6)
  }
}
