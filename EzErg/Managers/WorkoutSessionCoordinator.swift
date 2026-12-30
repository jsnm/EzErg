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

  private let trainer: TrainerManager
  private var persistence: PersistenceManager?
  private var lastTerminalEvent: WorkoutEngine.TerminalEvent?
  private var persistedRunIDs = Set<UUID>()
  private var audioCuesEnabled = true
  private var cueKeys = Set<String>()

  init(trainer: TrainerManager) {
    self.trainer = trainer
    let health = HealthManager()
    healthManager = health
    engine = WorkoutEngine(
      trainerManager: trainer,
      powerProvider: { [weak trainer] in trainer?.currentPowerWatts },
      heartRateProvider: { [weak health] in health?.currentHeartRate }
    )
    engine.onEvent = { [weak self] event in self?.handle(event) }
    engine.onEnded = { [weak self] event in self?.handle(event) }
  }

  func configure(context: ModelContext) { persistence = PersistenceManager(context: context) }

  @discardableResult
  func start(template: WorkoutTemplate, ftpWatts: Int, intensity: Double, audioCues: Bool) -> Bool {
    guard engine.state != .running, engine.state != .paused else {
      validationMessage = "A workout is already active."
      return false
    }
    if let message = template.validationMessage { validationMessage = message; return false }
    guard AppSettings.ftpRange.contains(ftpWatts) else { validationMessage = "FTP must be between 50 and 600 watts."; return false }
    guard trainer.isReady else { validationMessage = "Wait until the trainer is ready for ERG control."; return false }
    guard saveState.beginRun() else { validationMessage = "Retry saving the previous workout first."; return false }
    activeTemplate = template
    validationMessage = nil
    audioCuesEnabled = audioCues
    cueKeys.removeAll()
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
    if phase == .active, !trainer.isReady { trainer.reconnect() }
  }

  func stop() { engine.stop() }

  private func finalize(event: WorkoutEngine.TerminalEvent) {
    guard !persistedRunIDs.contains(event.runID) else { return }
    guard let persistence else {
      UIApplication.shared.isIdleTimerDisabled = false
      return
    }
    let didSave = saveState.save(runID: event.runID, makeSession: {
      WorkoutSession(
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
        summary: Self.buildSummary(from: event.samples),
        samples: event.samples
      )
    }, persist: persistence.saveSession)
    if didSave { persistedRunIDs.insert(event.runID) }
    healthManager.stopMonitoring()
    UIApplication.shared.isIdleTimerDisabled = false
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
