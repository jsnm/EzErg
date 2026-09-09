import SwiftUI

@main
struct EzErgWatchApp: App {
  @StateObject private var workout = WatchWorkoutManager()
  var body: some Scene {
    WindowGroup {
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
}
