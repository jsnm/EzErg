import AudioToolbox
import Combine
import SwiftData
import SwiftUI
import UIKit

@MainActor
final class WorkoutSessionCoordinator: ObservableObject {
  nonisolated deinit {} // See BUILD_SPEC.md, "Class deinitializers".

  let engine: WorkoutEngine
  let healthManager: HealthManager
  let saveState = SessionSaveState()
  @Published private(set) var activeTemplate: WorkoutTemplate?
  @Published private(set) var validationMessage: String?
  /// Name of a ride saved from a checkpoint after the app closed during it.
  @Published var recoveredWorkoutName: String?

  private let trainer: TrainerManager
  private var persistence: PersistenceManager?
  private var lastTerminalEvent: WorkoutEngine.TerminalEvent?
  private var persistedRunIDs = Set<UUID>()
  private var audioCuesEnabled = true
  private var cueKeys = Set<String>()
  private let checkpoints: RideCheckpointStore
  private let checkpointInterval = 10
  private var lastCheckpointSecond: Int?
  private var mayHaveInterruptedRide = true
  private var didRecoverySaveFail = false

  init(trainer: TrainerManager, checkpoints: RideCheckpointStore = RideCheckpointStore()) {
    self.trainer = trainer
    self.checkpoints = checkpoints
    let health = HealthManager()
    healthManager = health
    engine = WorkoutEngine(
      trainerManager: trainer,
      powerProvider: { [weak trainer] in trainer?.currentPowerWatts },
      heartRateProvider: { [weak health] in health?.currentHeartRate }
    )
    engine.onEvent = { [weak self] event in self?.handle(event) }
    engine.onEnded = { [weak self] event in self?.handle(event) }
    engine.onSample = { [weak self] second in self?.checkpointIfDue(at: second) }
  }

  func configure(context: ModelContext) { configure(persistence: PersistenceManager(context: context)) }
  func configure(persistence: PersistenceManager) { self.persistence = persistence }

  /// Saves a ride that was under way, or not yet saved, when the app last closed. It ends as stopped; it never resumes.
  func recoverInterruptedRide() throws {
    guard mayHaveInterruptedRide, let persistence else { return }
    if let checkpoint = try checkpoints.load() {
      let isNew: Bool
      do {
        isNew = try persistence.saveSessionIfMissing(id: checkpoint.runID) { Self.makeSession(from: checkpoint.event) }
      } catch {
        didRecoverySaveFail = true
        throw error
      }
      checkpoints.clear()
      // The Watch may still be recording the ride this app never got to stop.
      healthManager.stopMonitoring()
      // After a failed attempt the ride is already pending in the store, so it no longer counts as new.
      if isNew || didRecoverySaveFail { recoveredWorkoutName = checkpoint.templateName }
    }
    mayHaveInterruptedRide = false
  }

  /// Clears the previous ride's results before another workout is opened.
  func prepareForNewRun() {
    guard !saveState.hasUnsavedSession else { return }
    engine.reset()
    validationMessage = nil
  }

  @discardableResult
  func start(template: WorkoutTemplate, ftpWatts: Int, intensity: Double, audioCues: Bool) -> Bool {
    guard engine.state != .running, engine.state != .paused else {
      validationMessage = "A workout is already active."
      return false
    }
    if let message = template.validationMessage { validationMessage = message; return false }
    guard AppSettings.ftpRange.contains(ftpWatts) else { validationMessage = "FTP must be between 50 and 600 watts."; return false }
    guard trainer.isReady else { validationMessage = "Wait until the trainer is ready for ERG control."; return false }
    // Starting would overwrite the checkpoint, so an earlier ride must be safely in History first.
    do { try recoverInterruptedRide() } catch { validationMessage = "An earlier workout could not be saved. \(error.localizedDescription)"; return false }
    guard saveState.beginRun() else { validationMessage = "Retry saving the previous workout first."; return false }
    activeTemplate = template
    validationMessage = nil
    audioCuesEnabled = audioCues
    cueKeys.removeAll()
    lastCheckpointSecond = nil
    healthManager.requestAuthorization()
    healthManager.startMonitoring()
    UIApplication.shared.isIdleTimerDisabled = true
    guard engine.start(template: template, ftpWatts: ftpWatts, intensity: intensity) else {
      healthManager.stopMonitoring()
      UIApplication.shared.isIdleTimerDisabled = false
      validationMessage = "The workout could not be started."
      return false
    }
    return true
  }

  func retrySave() {
    guard let lastTerminalEvent else { return }
    finalize(event: lastTerminalEvent)
  }

  func handleScenePhase(_ phase: ScenePhase) {
    if phase != .active, engine.state == .running { engine.pause() }
    if phase != .active, let event = engine.interruptedEvent() { checkpoints.save(RideCheckpoint(event), waits: true) }
    if phase == .active { trainer.reconnectIfNeeded() }
  }

  private func checkpointIfDue(at second: Int) {
    if let lastCheckpointSecond, second - lastCheckpointSecond < checkpointInterval { return }
    guard let event = engine.interruptedEvent() else { return }
    lastCheckpointSecond = second
    checkpoints.save(RideCheckpoint(event))
  }

  func stop() { engine.stop() }

  private func finalize(event: WorkoutEngine.TerminalEvent) {
    guard !persistedRunIDs.contains(event.runID) else { return }
    checkpoints.save(RideCheckpoint(event), waits: true)
    guard let persistence else {
      UIApplication.shared.isIdleTimerDisabled = false
      return
    }
    let didSave = saveState.save(runID: event.runID, makeSession: { Self.makeSession(from: event) }, persist: persistence.saveSession)
    if didSave {
      persistedRunIDs.insert(event.runID)
      checkpoints.clear()
    }
    healthManager.stopMonitoring()
    UIApplication.shared.isIdleTimerDisabled = false
  }

  private static func makeSession(from event: WorkoutEngine.TerminalEvent) -> WorkoutSession {
    WorkoutSession(
      id: event.runID,
      templateId: event.templateID,
      name: event.templateName,
      startedAt: event.startedAt,
      endedAt: event.endedAt,
      status: event.status,
      ftpWatts: event.ftpWatts,
      intensityMultiplier: event.initialIntensityMultiplier,
      blockSizeSeconds: event.blockSizeSeconds,
      durationSeconds: event.activeDurationSeconds,
      plannedDurationSeconds: event.plannedDurationSeconds,
      targetMode: event.targetMode,
      targets: event.targets,
      summary: buildSummary(from: event.samples),
      samples: event.samples
    )
  }

  private func handle(_ event: WorkoutEngine.TerminalEvent) {
    lastTerminalEvent = event
    finalize(event: event)
  }

  static func buildSummary(from samples: [WorkoutSample]) -> WorkoutSummary {
    let valid = samples.filter(\.isPowerAvailable)
    let powers = valid.map(\.actualWatts)
    let average = powers.isEmpty ? 0 : Int((Double(powers.reduce(0, +)) / Double(powers.count)).rounded())
    let heartRates = samples.compactMap(\.heartRateBpm)
    let averageHeartRate = heartRates.isEmpty ? nil : Int((Double(heartRates.reduce(0, +)) / Double(heartRates.count)).rounded())
    let compliant = valid.filter { abs($0.actualWatts - $0.targetWatts) <= 10 }
    let compliance = valid.isEmpty ? 0 : Double(compliant.count) / Double(valid.count) * 100
    return WorkoutSummary(avgPower: average, maxPower: powers.max() ?? 0, avgHr: averageHeartRate, maxHr: heartRates.max(), compliancePercent: compliance)
  }

  private func handle(_ event: WorkoutEngine.Event) {
    guard audioCuesEnabled else { return }
    let key: String
    switch event {
    case .countdown(let seconds): key = "\(engine.currentBlockIndex)-\(seconds)"
    case .blockChanged(let index): key = "block-\(index)"
    case .completed: key = "completed"
    }
    guard cueKeys.insert(key).inserted else { return }
    switch event {
    case .countdown: AudioServicesPlaySystemSound(1104)
    case .blockChanged: UINotificationFeedbackGenerator().notificationOccurred(.success)
    case .completed: UINotificationFeedbackGenerator().notificationOccurred(.success); AudioServicesPlaySystemSound(1025)
    }
  }
}
