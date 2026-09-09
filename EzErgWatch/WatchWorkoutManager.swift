import HealthKit
import WatchConnectivity

@MainActor
final class WatchWorkoutManager: NSObject, ObservableObject {
  @Published private(set) var isRunning = false
  private let store = HKHealthStore()
  private var workoutSession: HKWorkoutSession?
  private var builder: HKLiveWorkoutBuilder?

  override init() {
    super.init()
    if WCSession.isSupported() { WCSession.default.delegate = self; WCSession.default.activate() }
  }

  func requestAndStart() {
    guard let heartRate = HKObjectType.quantityType(forIdentifier: .heartRate) else { return }
    let workout = HKObjectType.workoutType()
    store.requestAuthorization(toShare: [workout], read: [heartRate]) { [weak self] success, _ in
      Task { @MainActor in if success { try? self?.start() } }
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
    workoutSession?.end()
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
  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) { Task { @MainActor in isRunning = false } }
  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
    if toState == .ended { Task { @MainActor in isRunning = false } }
  }
}

extension WatchWorkoutManager: WCSessionDelegate {
  nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
  nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    Task { @MainActor in
      if message["workout"] as? String == "start" { requestAndStart() }
      if message["workout"] as? String == "stop" { stop() }
    }
  }
}
