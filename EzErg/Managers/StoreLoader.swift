import Combine
import Foundation
import SwiftData

/// Opening failures must never replace or delete the user's persistent store.
@MainActor
final class StoreLoader: ObservableObject {
  nonisolated deinit {} // See BUILD_SPEC.md, "Class deinitializers".

  static let schemaVersion = 2
  @Published private(set) var container: ModelContainer?
  @Published private(set) var errorMessage: String?
  private let openContainer: () throws -> ModelContainer

  init(openContainer: (() throws -> ModelContainer)? = nil) {
    self.openContainer = openContainer ?? Self.openPersistentContainer
  }

  func retry() {
    guard container == nil else { return }
    do {
      container = try openContainer()
      errorMessage = nil
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  static func openPersistentContainer() throws -> ModelContainer {
    // Preserve the existing schema and default store location. Future schema
    // changes need a migration plan; an opening error is never permission to reset.
    let schema = Schema([
      AppSettings.self,
      WorkoutTemplate.self,
      WorkoutSession.self,
      WorkoutSample.self,
      WorkoutSummary.self,
    ])
    let storeURL = URL.applicationSupportDirectory.appending(path: "default.store")
    try StoreMigrationBackup.prepareIfNeeded(storeURL: storeURL, targetVersion: schemaVersion)
    let configuration = ModelConfiguration(schema: schema, url: storeURL)
    let container = try ModelContainer(for: schema, configurations: [configuration])
    UserDefaults.standard.set(schemaVersion, forKey: StoreMigrationBackup.versionKey)
    return container
  }
}

enum StoreMigrationBackup {
  static let versionKey = "EzErgStoreSchemaVersion"

  static func prepareIfNeeded(
    storeURL: URL,
    targetVersion: Int,
    defaults: UserDefaults = .standard,
    fileManager: FileManager = .default
  ) throws {
    let currentVersion = defaults.integer(forKey: versionKey)
    guard currentVersion < targetVersion, fileManager.fileExists(atPath: storeURL.path) else { return }
    let backupDirectory = storeURL.deletingLastPathComponent()
      .appending(path: "MigrationBackups")
      .appending(path: "v\(currentVersion)-to-v\(targetVersion)")
    if fileManager.fileExists(atPath: backupDirectory.path) { return }
    try fileManager.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
    for suffix in ["", "-wal", "-shm"] {
      let source = URL(filePath: storeURL.path + suffix)
      guard fileManager.fileExists(atPath: source.path) else { continue }
      try fileManager.copyItem(at: source, to: backupDirectory.appending(path: source.lastPathComponent))
    }
  }
}
