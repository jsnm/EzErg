import HealthKit
import SwiftUI
import WatchKit

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
  nonisolated deinit {} // See BUILD_SPEC.md, "Class deinitializers".

  let workout = WatchWorkoutManager()

  /// The iPhone app started a workout and opened this app.
  func handle(_ workoutConfiguration: HKWorkoutConfiguration) { workout.requestAndStart() }
}

@main
struct EzErgWatchApp: App {
  @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate
  var body: some Scene {
    WindowGroup { WatchHomeView(workout: delegate.workout) }
  }
}

private struct WatchHomeView: View {
  @ObservedObject var workout: WatchWorkoutManager
  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: workout.isRunning ? "heart.fill" : "heart")
        .foregroundStyle(.red).font(.largeTitle)
      Text(workout.isRunning ? "Sending live heart rate" : "Ready for EzErg")
        .multilineTextAlignment(.center)
      Button(workout.isRunning ? "Stop" : "Start") {
        workout.isRunning ? workout.stop() : workout.requestAndStart()
      }
    }.padding()
  }
}
