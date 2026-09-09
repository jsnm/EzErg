import Combine
import Foundation

/// Keeps the same snapshot across failed saves and duplicate end notifications.
@MainActor
final class SessionSaveState: ObservableObject {
  @Published private(set) var pendingSession: WorkoutSession?
  @Published private(set) var didSave = false
  @Published private(set) var errorMessage: String?

  var hasUnsavedSession: Bool { pendingSession != nil }

  @discardableResult
  func beginRun() -> Bool {
    guard pendingSession == nil else { return false }
    didSave = false
    errorMessage = nil
    return true
  }

  @discardableResult
  func save(
    makeSession: () -> WorkoutSession,
    persist: (WorkoutSession) throws -> Void
  ) -> Bool {
    guard !didSave else { return true }
    let session = pendingSession ?? makeSession()
    pendingSession = session
    do {
      try persist(session)
      pendingSession = nil
      didSave = true
      errorMessage = nil
      return true
    } catch {
      errorMessage = error.localizedDescription
      return false
    }
  }
}
