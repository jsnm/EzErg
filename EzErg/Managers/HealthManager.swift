import Combine
import Foundation
import HealthKit
import WatchConnectivity

@MainActor
final class HealthManager: NSObject, ObservableObject {
  nonisolated deinit {} // See BUILD_SPEC.md, "Class deinitializers".

  enum AuthorizationState: Equatable {
    case idle, requesting, requestCompleted, unavailable
    case requestFailed(String)
  }

  @Published private(set) var currentHeartRate: Int?
  @Published private(set) var heartRateDate: Date?
  @Published private(set) var authorizationState: AuthorizationState = .idle
  @Published private(set) var sourceLabel = "No live heart rate"

  private let healthStore = HKHealthStore()
  private var timer: Timer?
  private var monitoringGeneration = 0
  private var isMonitoringWanted = false
  private let freshnessInterval: TimeInterval = 8
  private var rideStartedAt: Date?
  private var rideStoppedAt: Date?
  /// Waiting for WatchConnectivity to activate.
  private var hasUnsentRideState = false

  override init() {
    super.init()
    if WCSession.isSupported() {
      WCSession.default.delegate = self
      WCSession.default.activate()
    }
  }

  func requestAuthorization() {
    guard HKHealthStore.isHealthDataAvailable(),
          let heartRateType = HKObjectType.quantityType(forIdentifier: .heartRate) else {
      authorizationState = .unavailable
      return
    }
    authorizationState = .requesting
    isMonitoringWanted = true
    healthStore.requestAuthorization(toShare: [], read: [heartRateType]) { [weak self] completed, error in
      guard let manager = self else { return }
      Task { @MainActor in
        if let error { manager.authorizationState = .requestFailed(error.localizedDescription) }
        else if completed { 
          manager.authorizationState = .requestCompleted
          // The workout may have ended while the permission sheet was open.
          if manager.isMonitoringWanted { manager.startMonitoring() }
        }
        else { manager.authorizationState = .requestFailed("The Health request did not complete.") }
      }
    }
  }

  func startMonitoring() {
    guard authorizationState == .requestCompleted else { return }
    // Restart only the local poll. Sending the Watch a stop here would end and save a workout already in progress.
    timer?.invalidate()
    monitoringGeneration += 1
    fetchLatestHeartRate(generation: monitoringGeneration)
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      guard let manager = self else { return }
      Task { @MainActor in
        manager.expireIfNeeded()
        manager.fetchLatestHeartRate(generation: manager.monitoringGeneration)
      }
    }
    rideStartedAt = Date()
    sendRideState()
    launchWatchApp()
  }

  func stopMonitoring() {
    isMonitoringWanted = false
    monitoringGeneration += 1
    timer?.invalidate()
    timer = nil
    rideStoppedAt = Date()
    sendRideState()
    currentHeartRate = nil
    heartRateDate = nil
    sourceLabel = "No live heart rate"
  }

  /// Opens the Watch app, which starts its workout from the configuration. Heart rate is optional, so failure is ignored.
  private func launchWatchApp() {
    let configuration = HKWorkoutConfiguration()
    configuration.activityType = .cycling
    configuration.locationType = .indoor
    healthStore.startWatchApp(with: configuration) { [weak self] _, _ in
      // The ride may have ended while the Watch app was opening.
      guard let manager = self else { return }
      Task { @MainActor in
        guard !manager.isMonitoringWanted else { return }
        manager.rideStoppedAt = Date()
        manager.sendRideState()
      }
    }
  }

  private func sendRideState() {
    guard WCSession.isSupported() else { return }
    hasUnsentRideState = true
    deliverRideState()
  }

  /// Sends when the latest ride started and when the last one stopped. The system keeps only the newest application
  /// context for a Watch that is out of range, so each one carries both dates and a new ride cannot hide a missed stop.
  /// The message is the same state, sooner, when the Watch is reachable now.
  private func deliverRideState() {
    let session = WCSession.default
    guard hasUnsentRideState, session.activationState == .activated else { return }
    hasUnsentRideState = false
    guard session.isPaired, session.isWatchAppInstalled else { return }
    var state: [String: Any] = [:]
    if let rideStartedAt { state["startedAt"] = rideStartedAt.timeIntervalSince1970 }
    // The previous context covers a stop sent before this launch of the app.
    if let stoppedAt = rideStoppedAt?.timeIntervalSince1970 ?? session.applicationContext["stoppedAt"] as? TimeInterval {
      state["stoppedAt"] = stoppedAt
    }
    try? session.updateApplicationContext(state)
    if session.isReachable { session.sendMessage(state, replyHandler: nil) }
  }

  private func fetchLatestHeartRate(generation: Int) {
    guard let type = HKObjectType.quantityType(forIdentifier: .heartRate) else { return }
    let cutoff = Date().addingTimeInterval(-freshnessInterval)
    let predicate = HKQuery.predicateForSamples(withStart: cutoff, end: nil, options: .strictEndDate)
    let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
    let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: 1, sortDescriptors: [sort]) { [weak self] _, samples, error in
      let sample = samples?.first as? HKQuantitySample
      guard let manager = self else { return }
      Task { @MainActor in
        guard generation == manager.monitoringGeneration else { return }
        guard error == nil, let sample, Date().timeIntervalSince(sample.endDate) <= manager.freshnessInterval else {
          manager.expireIfNeeded()
          return
        }
        let bpm = sample.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        manager.publish(bpm: Int(bpm.rounded()), date: sample.endDate, source: "Apple Health")
      }
    }
    healthStore.execute(query)
  }

  private func publish(bpm: Int, date: Date, source: String) {
    guard (30...240).contains(bpm), Date().timeIntervalSince(date) <= freshnessInterval else { return }
    guard heartRateDate == nil || date >= heartRateDate! else { return }
    currentHeartRate = bpm
    heartRateDate = date
    sourceLabel = source
  }

  private func expireIfNeeded() {
    guard let heartRateDate, Date().timeIntervalSince(heartRateDate) > freshnessInterval else { return }
    currentHeartRate = nil
    self.heartRateDate = nil
    sourceLabel = "No live heart rate"
  }
}

extension HealthManager: WCSessionDelegate {
  nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
    Task { @MainActor [weak self] in self?.deliverRideState() }
  }
  nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
  nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

  nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    guard let bpm = message["heartRateBpm"] as? Int,
          let timestamp = message["timestamp"] as? TimeInterval else { return }
    Task { @MainActor [weak self] in
      self?.publish(bpm: bpm, date: Date(timeIntervalSince1970: timestamp), source: "Apple Watch live")
    }
  }
}
