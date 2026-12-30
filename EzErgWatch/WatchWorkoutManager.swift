import HealthKit
import WatchConnectivity

/// The iPhone's rides: when the latest started and when the last one stopped.
nonisolated struct PhoneRideState: Sendable {
  let startedAt: Date?
  let stoppedAt: Date?

  init(_ values: [String: Any]) {
    startedAt = (values["startedAt"] as? TimeInterval).map(Date.init(timeIntervalSince1970:))
    stoppedAt = (values["stoppedAt"] as? TimeInterval).map(Date.init(timeIntervalSince1970:))
  }

  var isRideActive: Bool {
    guard let startedAt else { return false }
    return stoppedAt.map { startedAt > $0 } ?? true
  }
}

@MainActor
final class WatchWorkoutManager: NSObject, ObservableObject {
  nonisolated deinit {} // See BUILD_SPEC.md, "Class deinitializers".

  @Published private(set) var isRunning = false
  private let store = HKHealthStore()
  private var workoutSession: HKWorkoutSession?
  private var builder: HKLiveWorkoutBuilder?
  /// When the current workout was first asked for; nil once stopped.
  private var requestedAt: Date?
  private var isPhoneRide = false
  /// The iPhone opened this app, but the last state received says its ride is over. Starts if newer state disagrees.
  private var isLaunchOnHold = false
  /// A new iPhone ride is waiting for the previous workout to finish saving.
  private var startsAfterEnding = false

  override init() {
    super.init()
    if WCSession.isSupported() { WCSession.default.delegate = self; WCSession.default.activate() }
  }

  /// The iPhone opened this app for a ride. That ride may already be over by the time the app is running.
  func phoneOpenedApp() {
    let state = PhoneRideState(WCSession.default.receivedApplicationContext)
    if !state.isRideActive, let stoppedAt = state.stoppedAt, Date().timeIntervalSince(stoppedAt) < 60 {
      isLaunchOnHold = true
      return
    }
    requestAndStart(isPhoneRide: true)
  }

  /// Only a message, which arrives at once, or an app launch may start a workout; a context can be old.
  private func apply(_ state: PhoneRideState, mayStart: Bool) {
    if let requestedAt {
      let belongsToEndedRide = state.stoppedAt.map { $0 >= requestedAt } ?? false
      if belongsToEndedRide || (isPhoneRide && !state.isRideActive) {
        let hadSession = workoutSession != nil
        stop()
        guard state.isRideActive else { return }
        if hadSession { startsAfterEnding = true } else { requestAndStart(isPhoneRide: true) }
        return
      }
    }
    if !state.isRideActive { startsAfterEnding = false; return }
    if requestedAt == nil, !startsAfterEnding, mayStart || isLaunchOnHold { requestAndStart(isPhoneRide: true) }
  }

  func requestAndStart(isPhoneRide: Bool = false) {
    isLaunchOnHold = false
    // A ride asks more than once (message and app launch); the first request is the one a stop is compared with.
    guard requestedAt == nil else { return }
    guard let heartRate = HKObjectType.quantityType(forIdentifier: .heartRate) else { return }
    requestedAt = Date()
    self.isPhoneRide = isPhoneRide
    let workout = HKObjectType.workoutType()
    store.requestAuthorization(toShare: [workout], read: [heartRate]) { [weak self] success, _ in
      Task { @MainActor in
        // A stop may have arrived while the permission sheet was open.
        guard let self, self.requestedAt != nil, !self.isRunning else { return }
        do {
          guard success else { throw CocoaError(.userCancelled) }
          try self.start()
        } catch {
          self.requestedAt = nil // Lets the rider or the iPhone ask again.
        }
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
    isLaunchOnHold = false
    startsAfterEnding = false
  }

  /// Ignores late callbacks from a session that has already been replaced.
  private func clearSession(_ id: ObjectIdentifier) {
    guard let workoutSession, ObjectIdentifier(workoutSession) == id else { return }
    self.workoutSession = nil
    builder = nil
    if isRunning { requestedAt = nil } // After stop(), a value here is a newer request.
    isRunning = false
  }

  private func startWaitingRide() {
    guard startsAfterEnding else { return }
    startsAfterEnding = false
    requestAndStart(isPhoneRide: true)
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
    Task { @MainActor in clearSession(id); startWaitingRide() }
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
    Task { @MainActor in
      clearSession(id)
      if toState == .ended { startWaitingRide() } // The previous workout has been saved.
    }
  }
}

extension WatchWorkoutManager: WCSessionDelegate {
  nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
  nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    let state = PhoneRideState(message)
    Task { @MainActor in apply(state, mayStart: true) }
  }

  nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
    let state = PhoneRideState(context)
    Task { @MainActor in apply(state, mayStart: false) }
  }
}
