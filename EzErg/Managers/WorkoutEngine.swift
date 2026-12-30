import Combine
import Foundation

@MainActor
final class WorkoutEngine: ObservableObject {
  nonisolated deinit {} // See BUILD_SPEC.md, "Class deinitializers".

  enum State: Equatable { case idle, running, paused, completed, stopped }
  enum Event: Equatable { case countdown(Int), blockChanged(Int), completed }

  struct TerminalEvent {
    let runID: UUID
    let status: SessionStatus
    let templateID: UUID
    let templateName: String
    let startedAt: Date
    let endedAt: Date
    let activeDurationSeconds: Int
    let plannedDurationSeconds: Int
    let ftpWatts: Int
    let initialIntensityMultiplier: Double
    let blockSizeSeconds: Int
    let targetMode: TargetMode
    let targets: [Double]
    let samples: [WorkoutSample]
  }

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
  var onEnded: ((TerminalEvent) -> Void)?
  var onSample: ((Int) -> Void)?

  private var tickTask: Task<Void, Never>?
  private var runID: UUID?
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
    guard canTransition(to: .running),
          template.validationMessage == nil,
          AppSettings.ftpRange.contains(ftpWatts),
          trainer?.isReady != false else { return false }
    stopTicker()
    runID = UUID()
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
    guard transition(to: .running) else { return false }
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
    guard state == .running else { return }
    accumulatedActiveTime = activeDuration
    runAnchor = nil
    stopTicker()
    trainer?.pauseWorkout()
    _ = transition(to: .paused)
  }

  func resume() {
    guard state == .paused else { return }
    runAnchor = now()
    trainer?.startOrResumeWorkout()
    guard transition(to: .running) else { return }
    updateTarget(send: true, force: true)
    startTicker()
  }

  func stop(status: State = .stopped) {
    guard state == .running || state == .paused else { return }
    if state == .running { refresh() }
    guard state == .running || state == .paused else { return }
    finish(status: status == .completed ? .completed : .stopped)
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
      finish(status: .completed)
    }
  }

  /// Clears a finished run so its time and samples do not appear under the next workout.
  func reset() {
    guard state == .completed || state == .stopped, transition(to: .idle) else { return }
    runID = nil
    activeTemplate = nil
    startedAt = nil
    endedAt = nil
    elapsedSeconds = 0
    remainingSeconds = 0
    activeDuration = 0
    accumulatedActiveTime = 0
    currentTargetWatts = 0
    currentBlockIndex = 0
    currentBlockRemainingSeconds = 0
    samples = []
    overrideWatts = nil
  }

  /// The active run as it would be saved if the app were closed now; nil when no run is active.
  func interruptedEvent() -> TerminalEvent? {
    guard state == .running || state == .paused else { return nil }
    return makeEvent(status: .stopped, endedAt: Date())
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

  private func finish(status: SessionStatus) {
    let terminalState: State = status == .completed ? .completed : .stopped
    let endedAt = Date()
    guard canTransition(to: terminalState), let event = makeEvent(status: status, endedAt: endedAt) else { return }

    stopTicker()
    runAnchor = nil
    accumulatedActiveTime = activeDuration
    self.endedAt = endedAt

    trainer?.stopWorkout()
    guard transition(to: terminalState) else { return }
    if status == .completed { onEvent?(.completed) }
    onEnded?(event)
  }

  private func makeEvent(status: SessionStatus, endedAt: Date) -> TerminalEvent? {
    guard let runID, let template = activeTemplate, let startedAt else { return nil }
    return TerminalEvent(
      runID: runID,
      status: status,
      templateID: template.id,
      templateName: template.name,
      startedAt: startedAt,
      endedAt: endedAt,
      activeDurationSeconds: max(0, Int(activeDuration.rounded())),
      plannedDurationSeconds: template.durationSeconds,
      ftpWatts: startFtpWatts,
      initialIntensityMultiplier: startIntensityMultiplier,
      blockSizeSeconds: template.blockSizeSeconds,
      targetMode: template.targetMode,
      targets: template.targets,
      samples: samples
    )
  }

  private func canTransition(to newState: State) -> Bool {
    switch (state, newState) {
    case (.idle, .running), (.completed, .running), (.stopped, .running),
         (.running, .paused), (.paused, .running),
         (.running, .completed), (.running, .stopped), (.paused, .stopped),
         (.completed, .idle), (.stopped, .idle):
      return true
    default:
      return false
    }
  }

  @discardableResult
  private func transition(to newState: State) -> Bool {
    guard canTransition(to: newState) else { return false }
    state = newState
    return true
  }

  private func updateTarget(send: Bool, force: Bool = false) {
    guard let template = activeTemplate else { currentTargetWatts = 0; return }
    let targets = template.targets
    guard !targets.isEmpty else { currentTargetWatts = 0; return }
    let index = Self.blockIndex(elapsedSeconds: elapsedSeconds, blockSizeSeconds: template.blockSizeSeconds, targetCount: targets.count)
    currentBlockIndex = index
    currentBlockRemainingSeconds = max(0, template.blockSizeSeconds - (elapsedSeconds - index * template.blockSizeSeconds))
    let planned = Self.effectiveTargetWatts(targetValue: targets[index], mode: template.targetMode, ftpWatts: startFtpWatts, intensityMultiplier: currentIntensityMultiplier)
    let nextTarget = overrideWatts ?? planned
    let changed = nextTarget != currentTargetWatts
    currentTargetWatts = nextTarget
    if send && (changed || force) { trainer?.setTargetWatts(nextTarget) }
    // Blocks are only 30 seconds long, so cue the rider when the effort changes, not at every block.
    if index != lastAnnouncedBlock {
      let previous = lastAnnouncedBlock
      lastAnnouncedBlock = index
      if previous < 0 || (overrideWatts == nil && targets[previous] != targets[index]) { onEvent?(.blockChanged(index)) }
    }
    let isLastBlock = index == targets.count - 1
    let changesNext = isLastBlock || (overrideWatts == nil && targets[index + 1] != targets[index])
    if changesNext && currentBlockRemainingSeconds <= 3 && currentBlockRemainingSeconds > 0 { onEvent?(.countdown(currentBlockRemainingSeconds)) }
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
    onSample?(elapsedSeconds)
  }
}
