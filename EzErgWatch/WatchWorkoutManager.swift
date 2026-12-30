import HealthKit
import WatchConnectivity

@MainActor
final class WatchWorkoutManager: NSObject, ObservableObject {
  nonisolated deinit {} // See BUILD_SPEC.md, "Class deinitializers".

  @Published private(set) var isRunning = false
  private let store = HKHealthStore()
  private var workoutSession: HKWorkoutSession?
  private var builder: HKLiveWorkoutBuilder?
  /// When a workout was last asked for; nil once stopped.
  private var requestedAt: Date?

  override init() {
    super.init()
    if WCSession.isSupported() { WCSession.default.delegate = self; WCSession.default.activate() }
  }

  func requestAndStart() {
    guard let heartRate = HKObjectType.quantityType(forIdentifier: .heartRate) else { return }
    requestedAt = Date()
    let workout = HKObjectType.workoutType()
    store.requestAuthorization(toShare: [workout], read: [heartRate]) { [weak self] success, _ in
      Task { @MainActor in
        // A stop may have arrived while the permission sheet was open.
        guard success, let self, self.requestedAt != nil else { return }
        try? self.start()
      }
    }
  }

  func start() throws {
    guard !isRunning else { return }
    let configuration = HKWorkoutConfiguration()
    configuration.activityType = .cycling
    configuration.locationType = .indoor
    let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
    let builder = session.associatedWorkoutBuilder()
    session.delegate = self
    builder.delegate = self
    builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
    workoutSession = session
    self.builder = builder
    let date = Date()
    session.startActivity(with: date)
    builder.beginCollection(withStart: date) { _, _ in }
    isRunning = true
  }

  func stop() {
    // The delegate saves the workout once the session reaches .stopped, then ends it.
    workoutSession?.stopActivity(with: Date())
    isRunning = false
    requestedAt = nil
  }

  /// Applies a stop from the iPhone unless it was sent before the current workout was asked for.
  private func stop(sentAt date: Date) {
    guard let requestedAt, date >= requestedAt else { return }
    stop()
  }

  /// Ignores late callbacks from a session that has already been replaced.
  private func clearSession(_ id: ObjectIdentifier) {
    guard let workoutSession, ObjectIdentifier(workoutSession) == id else { return }
    self.workoutSession = nil
    builder = nil
    isRunning = false
  }
}

extension WatchWorkoutManager: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
  nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
    guard let type = HKQuantityType.quantityType(forIdentifier: .heartRate), collectedTypes.contains(type),
          let quantity = workoutBuilder.statistics(for: type)?.mostRecentQuantity() else { return }
    let bpm = Int(quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())).rounded())
    let message: [String: Any] = ["heartRateBpm": bpm, "timestamp": Date().timeIntervalSince1970]
    if WCSession.default.isReachable { WCSession.default.sendMessage(message, replyHandler: nil) }
  }
  nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
    let id = ObjectIdentifier(workoutSession)
    Task { @MainActor in clearSession(id) }
  }
  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
    if toState == .stopped {
      let builder = workoutSession.associatedWorkoutBuilder()
      builder.endCollection(withEnd: date) { _, _ in
        builder.finishWorkout { _, _ in workoutSession.end() }
      }
    }
    guard toState == .stopped || toState == .ended else { return }
    let id = ObjectIdentifier(workoutSession)
    Task { @MainActor in clearSession(id) }
  }
}

extension WatchWorkoutManager: WCSessionDelegate {
  nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
  nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    let command = message["workout"] as? String
    let date = Date(timeIntervalSince1970: message["date"] as? TimeInterval ?? Date().timeIntervalSince1970)
    Task { @MainActor in
      if command == "start" { requestAndStart() }
      if command == "stop" { stop(sentAt: date) }
    }
  }

  /// A context can arrive long after it was sent, so it may end a workout but never start one.
  nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
    guard context["workout"] as? String == "stop", let timestamp = context["date"] as? TimeInterval else { return }
    Task { @MainActor in stop(sentAt: Date(timeIntervalSince1970: timestamp)) }
  }
}
