import Combine
import Foundation

@MainActor
final class WorkoutEngine: ObservableObject {
  enum State { case idle, running, paused, completed, stopped }
  enum Event: Equatable { case countdown(Int), blockChanged(Int), completed }

  @Published private(set) var state: State = .idle
  @Published private(set) var elapsedSeconds = 0
  @Published private(set) var remainingSeconds = 0
  @Published private(set) var currentTargetWatts = 0
  @Published private(set) var currentBlockIndex = 0
  @Published private(set) var currentBlockRemainingSeconds = 0
  @Published private(set) var samples: [WorkoutSample] = []
  @Published private(set) var startedAt: Date?
  @Published private(set) var endedAt: Date?
  @Published private(set) var overrideWatts: Int?

  private(set) var startFtpWatts = 0
  private(set) var startIntensityMultiplier = 1.0
  private(set) var currentIntensityMultiplier = 1.0
  private(set) var activeDuration: TimeInterval = 0
  private(set) var activeTemplate: WorkoutTemplate?
  var onEvent: ((Event) -> Void)?

  private var tickTask: Task<Void, Never>?
  private var runAnchor: TimeInterval?
  private var accumulatedActiveTime: TimeInterval = 0
  private var lastSampleSecond = -1
  private var lastAnnouncedBlock = -1
  private let now: () -> TimeInterval
  private weak var trainer: TrainerControlling?
  private let powerProvider: () -> Int?
  private let heartRateProvider: () -> Int?

  init(
    trainerManager: TrainerControlling? = nil,
    powerProvider: @escaping () -> Int? = { nil },
    heartRateProvider: @escaping () -> Int? = { nil },
    now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
  ) {
    trainer = trainerManager
    self.powerProvider = powerProvider
    self.heartRateProvider = heartRateProvider
    self.now = now
  }

  @discardableResult
  func start(template: WorkoutTemplate, ftpWatts: Int, intensity: Double) -> Bool {
    guard template.validationMessage == nil, AppSettings.ftpRange.contains(ftpWatts), trainer?.isReady != false else { return false }
    stopTicker()
    activeTemplate = template
    startFtpWatts = ftpWatts
    startIntensityMultiplier = Self.clampedIntensity(intensity)
    currentIntensityMultiplier = startIntensityMultiplier
    startedAt = Date()
    endedAt = nil
    elapsedSeconds = 0
    activeDuration = 0
    accumulatedActiveTime = 0
    runAnchor = now()
    remainingSeconds = template.durationSeconds
    samples = []
    overrideWatts = nil
    lastSampleSecond = -1
    lastAnnouncedBlock = -1
    state = .running
    trainer?.startOrResumeWorkout()
    updateTarget(send: true, force: true)
    recordSample()
    startTicker()
    return true
  }

  func updateIntensity(_ intensity: Double) {
    currentIntensityMultiplier = Self.clampedIntensity(intensity)
    guard state == .running || state == .paused else { return }
    updateTarget(send: state == .running)
  }

  func setOverrideWatts(_ watts: Int?) {
    overrideWatts = watts.map { min(max($0, 0), WorkoutTemplate.maximumTargetWatts) }
    guard state == .running || state == .paused else { return }
    updateTarget(send: state == .running)
  }

  func pause() {
    guard state == .running else { return }
    refresh()
    accumulatedActiveTime = activeDuration
    runAnchor = nil
    state = .paused
    stopTicker()
    trainer?.pauseWorkout()
  }

  func resume() {
    guard state == .paused else { return }
    runAnchor = now()
    state = .running
    trainer?.startOrResumeWorkout()
    updateTarget(send: true, force: true)
    startTicker()
  }

  func stop(status: State = .stopped) {
    guard state == .running || state == .paused else { return }
    if state == .running { refresh() }
    stopTicker()
    runAnchor = nil
    accumulatedActiveTime = activeDuration
    state = status
    endedAt = Date()
    trainer?.stopWorkout()
  }

  func refresh() {
    guard state == .running, let template = activeTemplate, let runAnchor else { return }
    activeDuration = min(Double(template.durationSeconds), accumulatedActiveTime + max(0, now() - runAnchor))
    let newElapsed = min(template.durationSeconds, Int(activeDuration.rounded(.down)))
    elapsedSeconds = newElapsed
    remainingSeconds = max(0, template.durationSeconds - newElapsed)
    updateTarget(send: true)
    if newElapsed != lastSampleSecond { recordSample() }
    if activeDuration >= Double(template.durationSeconds) {
      stopTicker()
      self.runAnchor = nil
      accumulatedActiveTime = activeDuration
      state = .completed
      endedAt = Date()
      trainer?.stopWorkout()
      onEvent?(.completed)
    }
  }

  func projectedTargets() -> [Int] {
    guard let template = activeTemplate else { return [] }
    return template.targets.map {
      Self.effectiveTargetWatts(targetValue: $0, mode: template.targetMode, ftpWatts: startFtpWatts, intensityMultiplier: currentIntensityMultiplier)
    }
  }

  private func startTicker() {
    stopTicker()
    tickTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled, let self else { return }
        self.refresh()
      }
    }
  }

  private func stopTicker() { tickTask?.cancel(); tickTask = nil }

  private func updateTarget(send: Bool, force: Bool = false) {
    guard let template = activeTemplate, !template.targets.isEmpty else { currentTargetWatts = 0; return }
    let index = Self.blockIndex(elapsedSeconds: elapsedSeconds, blockSizeSeconds: template.blockSizeSeconds, targetCount: template.targets.count)
    currentBlockIndex = index
    currentBlockRemainingSeconds = max(0, template.blockSizeSeconds - (elapsedSeconds - index * template.blockSizeSeconds))
    let planned = Self.effectiveTargetWatts(targetValue: template.targets[index], mode: template.targetMode, ftpWatts: startFtpWatts, intensityMultiplier: currentIntensityMultiplier)
    let nextTarget = overrideWatts ?? planned
    let changed = nextTarget != currentTargetWatts
    currentTargetWatts = nextTarget
    if send && (changed || force) { trainer?.setTargetWatts(nextTarget) }
    if index != lastAnnouncedBlock {
      lastAnnouncedBlock = index
      onEvent?(.blockChanged(index))
    }
    if currentBlockRemainingSeconds <= 3 && currentBlockRemainingSeconds > 0 { onEvent?(.countdown(currentBlockRemainingSeconds)) }
  }

  nonisolated static func effectiveTargetWatts(targetValue: Double, mode: TargetMode, ftpWatts: Int, intensityMultiplier: Double) -> Int {
    guard targetValue.isFinite, intensityMultiplier.isFinite else { return 0 }
    let raw = mode == .percentFtp ? Double(ftpWatts) * targetValue * intensityMultiplier : targetValue * intensityMultiplier
    guard raw.isFinite else { return 0 }
    return min(max(Int(raw.rounded()), 0), WorkoutTemplate.maximumTargetWatts)
  }

  nonisolated static func blockIndex(elapsedSeconds: Int, blockSizeSeconds: Int, targetCount: Int) -> Int {
    guard targetCount > 0 else { return 0 }
    return min(targetCount - 1, max(0, elapsedSeconds) / max(1, blockSizeSeconds))
  }

  private static func clampedIntensity(_ value: Double) -> Double {
    guard value.isFinite else { return 1 }
    return min(max(value, 0.5), 1.5)
  }

  private func recordSample() {
    lastSampleSecond = elapsedSeconds
    samples.append(WorkoutSample(timestamp: Date(), activeElapsedSeconds: elapsedSeconds, targetWatts: currentTargetWatts, actualWatts: powerProvider(), heartRateBpm: heartRateProvider()))
  }
}
