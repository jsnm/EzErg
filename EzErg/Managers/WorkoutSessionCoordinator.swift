import AudioToolbox
import Combine
import SwiftData
import SwiftUI
import UIKit

@MainActor
final class WorkoutSessionCoordinator: ObservableObject {
  let engine: WorkoutEngine
  let healthManager: HealthManager
  let saveState = SessionSaveState()
  @Published private(set) var activeTemplate: WorkoutTemplate?
  @Published private(set) var validationMessage: String?

  private let trainer: TrainerManager
  private var persistence: PersistenceManager?
  private var stateSubscription: AnyCancellable?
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
    stateSubscription = engine.$state.dropFirst().sink { [weak self] state in
      guard state == .completed || state == .stopped else { return }
      self?.finalize(status: state == .completed ? .completed : .stopped)
    }
  }

  func configure(context: ModelContext) { persistence = PersistenceManager(context: context) }

  @discardableResult
  func start(template: WorkoutTemplate, ftpWatts: Int, intensity: Double, audioCues: Bool) -> Bool {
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
    return engine.start(template: template, ftpWatts: ftpWatts, intensity: intensity)
  }

  func retrySave() {
    finalize(status: engine.state == .completed ? .completed : .stopped)
  }

  func handleScenePhase(_ phase: ScenePhase) {
    if phase != .active, engine.state == .running { engine.pause() }
    if phase == .active, !trainer.isReady { trainer.reconnect() }
  }

  func stop() { engine.stop() }

  private func finalize(status: SessionStatus) {
    guard let template = activeTemplate, let startedAt = engine.startedAt, let persistence else {
      UIApplication.shared.isIdleTimerDisabled = false
      return
    }
    engine.refresh()
    let copiedSamples = engine.samples
    let activeSeconds = max(0, Int(engine.activeDuration.rounded()))
    saveState.save(makeSession: {
      WorkoutSession(
        templateId: template.id,
        name: template.name,
        startedAt: startedAt,
        endedAt: engine.endedAt ?? Date(),
        status: status,
        ftpWatts: engine.startFtpWatts,
        intensityMultiplier: engine.startIntensityMultiplier,
        blockSizeSeconds: template.blockSizeSeconds,
        durationSeconds: activeSeconds,
        plannedDurationSeconds: template.durationSeconds,
        targetMode: template.targetMode,
        targets: template.targets,
        summary: Self.buildSummary(from: copiedSamples),
        samples: copiedSamples
      )
    }, persist: persistence.saveSession)
    healthManager.stopMonitoring()
    UIApplication.shared.isIdleTimerDisabled = false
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
