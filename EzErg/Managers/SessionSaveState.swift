import Combine
import Foundation

/// Keeps the same snapshot across failed saves and duplicate end notifications.
@MainActor
final class SessionSaveState: ObservableObject {
  nonisolated deinit {} // See BUILD_SPEC.md, "Class deinitializers".

  @Published private(set) var pendingSession: WorkoutSession?
  @Published private(set) var didSave = false
  @Published private(set) var errorMessage: String?

  var hasUnsavedSession: Bool { pendingSession != nil }
  private var persistedRunIDs = Set<UUID>()

  @discardableResult
  func beginRun() -> Bool {
    guard pendingSession == nil else { return false }
    didSave = false
    errorMessage = nil
    return true
  }

  @discardableResult
  func save(
    runID: UUID? = nil,
    makeSession: () -> WorkoutSession,
    persist: (WorkoutSession) throws -> Void
  ) -> Bool {
    if let runID, persistedRunIDs.contains(runID) { return true }
    guard !didSave else { return true }
    let session = pendingSession ?? makeSession()
    pendingSession = session
    do {
      try persist(session)
      pendingSession = nil
      didSave = true
      if let runID { persistedRunIDs.insert(runID) }
      errorMessage = nil
      return true
    } catch {
      errorMessage = error.localizedDescription
      return false
    }
  }
}
