import SwiftData
import XCTest
@testable import EzErg

@MainActor
final class RideRecoveryTests: XCTestCase {
  private var folder: URL!
  private var fileURL: URL { folder.appending(path: "ActiveWorkout.json") }

  override func setUp() async throws {
    folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: folder)
  }

  private func makeContainer() throws -> ModelContainer {
    try ModelContainer(
      for: WorkoutSession.self, WorkoutSample.self, WorkoutSummary.self, WorkoutTemplate.self, AppSettings.self,
      configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
  }

  /// A ride 12 seconds in, with one second of missing power.
  private func makeInterruptedRide() throws -> RideCheckpoint {
    var clock = 0.0
    var power: Int? = 190
    let engine = WorkoutEngine(powerProvider: { power }, heartRateProvider: { 140 }, now: { clock })
    let template = WorkoutTemplate(name: "Interrupted", durationSeconds: 60, targetMode: .percentFtp, targets: [0.5, 1])
    XCTAssertNil(engine.interruptedEvent())
    XCTAssertTrue(engine.start(template: template, ftpWatts: 400, intensity: 1))
    for second in 1...12 { clock = Double(second); power = second == 6 ? nil : 190; engine.refresh() }
    let checkpoint = RideCheckpoint(try XCTUnwrap(engine.interruptedEvent()))
    engine.stop()
    return checkpoint
  }

  func testCheckpointSurvivesRelaunchAndIsSavedOnce() throws {
    let ride = try makeInterruptedRide()
    RideCheckpointStore(url: fileURL).save(ride, waits: true)
    let container = try makeContainer()

    for _ in 0..<2 {
      let coordinator = WorkoutSessionCoordinator(trainer: TrainerManager(), checkpoints: RideCheckpointStore(url: fileURL))
      coordinator.configure(context: container.mainContext)
      try coordinator.recoverInterruptedRide()
      // As if the app closed again after saving but before removing the file.
      RideCheckpointStore(url: fileURL).save(ride, waits: true)
    }

    let saved = try ModelContext(container).fetch(FetchDescriptor<WorkoutSession>())
    XCTAssertEqual(saved.count, 1)
    let session = try XCTUnwrap(saved.first)
    XCTAssertEqual(session.id, ride.runID)
    XCTAssertEqual(session.status, .stopped)
    XCTAssertEqual(session.durationSeconds, 12)
    XCTAssertEqual(session.targets, [0.5, 1])
    XCTAssertEqual(session.samples.count, 13)
    XCTAssertEqual(session.samples.filter { !$0.isPowerAvailable }.map(\.activeElapsedSeconds), [6])
    XCTAssertEqual(session.summary?.avgPower, 190)
    XCTAssertEqual(session.summary?.avgHr, 140)
  }

  func testRecoveryRemovesTheCheckpointAndReportsTheRide() throws {
    let store = RideCheckpointStore(url: fileURL)
    store.save(try makeInterruptedRide(), waits: true)
    let container = try makeContainer()
    let coordinator = WorkoutSessionCoordinator(trainer: TrainerManager(), checkpoints: store)
    coordinator.configure(context: container.mainContext)
    try coordinator.recoverInterruptedRide()
    XCTAssertEqual(coordinator.recoveredWorkoutName, "Interrupted")
    XCTAssertNil(try store.load())
  }

  func testFailedRecoverySaveRetriesWithoutDuplicating() throws {
    let container = try makeContainer()
    let context = container.mainContext
    var shouldFail = true
    let persistence = PersistenceManager(context: context, commit: {
      if shouldFail { throw CocoaError(.fileWriteOutOfSpace) }
      try context.save()
    })
    let id = UUID()
    let makeSession = {
      WorkoutSession(id: id, name: "Run", startedAt: Date(), status: .stopped, ftpWatts: 250, intensityMultiplier: 1,
                     durationSeconds: 30, targetMode: .percentFtp, targets: [0.7])
    }
    XCTAssertThrowsError(try persistence.saveSessionIfMissing(id: id, makeSession: makeSession))
    shouldFail = false
    _ = try persistence.saveSessionIfMissing(id: id, makeSession: makeSession)
    XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<WorkoutSession>()), 1)
  }

  func testRiderIsToldWhenRecoverySucceedsOnRetry() throws {
    let store = RideCheckpointStore(url: fileURL)
    store.save(try makeInterruptedRide(), waits: true)
    let container = try makeContainer()
    let context = container.mainContext
    var shouldFail = true
    let coordinator = WorkoutSessionCoordinator(trainer: TrainerManager(), checkpoints: store)
    coordinator.configure(persistence: PersistenceManager(context: context, commit: {
      if shouldFail { throw CocoaError(.fileWriteOutOfSpace) }
      try context.save()
    }))
    XCTAssertThrowsError(try coordinator.recoverInterruptedRide())
    XCTAssertNil(coordinator.recoveredWorkoutName)
    XCTAssertNotNil(try store.load())
    shouldFail = false
    try coordinator.recoverInterruptedRide()
    XCTAssertEqual(coordinator.recoveredWorkoutName, "Interrupted")
    XCTAssertNil(try store.load())
    XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<WorkoutSession>()), 1)
  }

  func testUnreadableCheckpointIsSetAsideNotDeleted() throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("not a ride".utf8).write(to: fileURL)
    XCTAssertNil(try RideCheckpointStore(url: fileURL).load())
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    XCTAssertEqual(files.count, 1)
    XCTAssertTrue(files[0].contains("unreadable"))
  }
}
