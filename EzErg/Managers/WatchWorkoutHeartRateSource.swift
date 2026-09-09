#if os(watchOS)
import Foundation
import HealthKit
import WatchConnectivity

/// The watch companion owns a live workout session and forwards heart-rate
/// samples to the phone. The phone remains fully usable when this source is absent.
final class WatchWorkoutHeartRateSource: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
  private let store = HKHealthStore()
  private var session: HKWorkoutSession?
  private var builder: HKLiveWorkoutBuilder?

  func start() throws {
    let configuration = HKWorkoutConfiguration()
    configuration.activityType = .cycling
    configuration.locationType = .indoor
    let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
    let builder = session.associatedWorkoutBuilder()
    session.delegate = self
    builder.delegate = self
    builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
    self.session = session
    self.builder = builder
    let start = Date()
    session.startActivity(with: start)
    builder.beginCollection(withStart: start) { _, _ in }
  }

  func stop() { session?.end() }

  func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
    guard let type = HKQuantityType.quantityType(forIdentifier: .heartRate), collectedTypes.contains(type),
          let value = workoutBuilder.statistics(for: type)?.mostRecentQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute())) else { return }
    let message: [String: Any] = ["heartRateBpm": Int(value.rounded()), "timestamp": Date().timeIntervalSince1970]
    if WCSession.default.isReachable { WCSession.default.sendMessage(message, replyHandler: nil) }
  }

  func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
  func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {}
  func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {}
}
#endif
