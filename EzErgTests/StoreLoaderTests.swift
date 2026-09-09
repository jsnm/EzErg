import XCTest
import SwiftData
@testable import EzErg

final class StoreLoaderTests: XCTestCase {
  @MainActor
  func testRepeatedOpeningFailuresPreserveStoreFiles() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let filenames = ["default.store", "default.store-wal", "default.store-shm"]
    let original = Data("saved workout data".utf8)
    for filename in filenames {
      try original.write(to: directory.appendingPathComponent(filename))
    }
    var attempts = 0
    let loader = StoreLoader {
      attempts += 1
      throw CocoaError(.fileReadCorruptFile)
    }

    loader.retry()
    loader.retry()

    XCTAssertEqual(attempts, 2)
    XCTAssertNil(loader.container)
    XCTAssertNotNil(loader.errorMessage)
    for filename in filenames {
      XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(filename)), original)
    }
  }

  @MainActor
  func testRetryCanRecoverWithoutReopeningSuccessfulContainer() throws {
    let container = try ModelContainer(
      for: AppSettings.self,
      configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    var attempts = 0
    let loader = StoreLoader {
      attempts += 1
      if attempts == 1 { throw CocoaError(.fileReadNoPermission) }
      return container
    }

    loader.retry()
    XCTAssertNotNil(loader.errorMessage)
    loader.retry()
    XCTAssertTrue(loader.container === container)
    XCTAssertNil(loader.errorMessage)
    loader.retry()
    XCTAssertEqual(attempts, 2)
  }

  func testMigrationBackupCopiesPriorStoreAndSidecarsWithoutDeletingOriginals() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = directory.appendingPathComponent("default.store")
    for suffix in ["", "-wal", "-shm"] { try Data("prior".utf8).write(to: URL(filePath: store.path + suffix)) }
    let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
    defaults.set(1, forKey: StoreMigrationBackup.versionKey)
    try StoreMigrationBackup.prepareIfNeeded(storeURL: store, targetVersion: 2, defaults: defaults)
    for suffix in ["", "-wal", "-shm"] {
      XCTAssertEqual(try Data(contentsOf: URL(filePath: store.path + suffix)), Data("prior".utf8))
      let backup = directory.appending(path: "MigrationBackups/v1-to-v2/default.store\(suffix)")
      XCTAssertEqual(try Data(contentsOf: backup), Data("prior".utf8))
    }
  }
}
