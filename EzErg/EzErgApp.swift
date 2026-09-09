import SwiftUI
import SwiftData

@main
struct EzErgApp: App {
  @StateObject private var storeLoader = StoreLoader()

  var body: some Scene {
    WindowGroup {
      Group {
        if let container = storeLoader.container {
          AppRootView()
            .modelContainer(container)
        } else {
          VStack(spacing: 16) {
            Image(systemName: "externaldrive.badge.exclamationmark")
              .font(.largeTitle)
            Text("Unable to Open Saved Data")
              .font(.title2.bold())
            Text("Your saved files have been kept. Retry opening them, or close the app and try again later.")
              .multilineTextAlignment(.center)
            if let errorMessage = storeLoader.errorMessage {
              Text(errorMessage)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            }
            Button("Retry") {
              storeLoader.retry()
            }
            .buttonStyle(.borderedProminent)
          }
          .padding()
        }
      }
      .task { storeLoader.retry() }
    }
  }
}
