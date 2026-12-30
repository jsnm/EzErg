import Foundation
import os

/// A value copy of a ride, written to disk while it is under way so that it survives the app being closed.
nonisolated struct RideCheckpoint: Codable, Equatable, Sendable {
  struct Sample: Codable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let second: Int
    let target: Int
    let actual: Int?
    let heartRate: Int?
  }

  let runID: UUID
  let status: SessionStatus
  let templateID: UUID
  let templateName: String
  let startedAt: Date
  let endedAt: Date
  let activeDurationSeconds: Int
  let plannedDurationSeconds: Int
  let ftpWatts: Int
  let intensityMultiplier: Double
  let blockSizeSeconds: Int
  let targetMode: TargetMode
  let targets: [Double]
  let samples: [Sample]
}

@MainActor
extension RideCheckpoint {
  init(_ event: WorkoutEngine.TerminalEvent) {
    self.init(
      runID: event.runID,
      status: event.status,
      templateID: event.templateID,
      templateName: event.templateName,
      startedAt: event.startedAt,
      endedAt: event.endedAt,
      activeDurationSeconds: event.activeDurationSeconds,
      plannedDurationSeconds: event.plannedDurationSeconds,
      ftpWatts: event.ftpWatts,
      intensityMultiplier: event.initialIntensityMultiplier,
      blockSizeSeconds: event.blockSizeSeconds,
      targetMode: event.targetMode,
      targets: event.targets,
      samples: event.samples.map {
        Sample(id: $0.id, timestamp: $0.timestamp, second: $0.activeElapsedSeconds, target: $0.targetWatts,
               actual: $0.isPowerAvailable ? $0.actualWatts : nil, heartRate: $0.heartRateBpm)
      }
    )
  }

  var event: WorkoutEngine.TerminalEvent {
    WorkoutEngine.TerminalEvent(
      runID: runID,
      status: status,
      templateID: templateID,
      templateName: templateName,
      startedAt: startedAt,
      endedAt: endedAt,
      activeDurationSeconds: activeDurationSeconds,
      plannedDurationSeconds: plannedDurationSeconds,
      ftpWatts: ftpWatts,
      initialIntensityMultiplier: intensityMultiplier,
      blockSizeSeconds: blockSizeSeconds,
      targetMode: targetMode,
      targets: targets,
      samples: samples.map {
        WorkoutSample(id: $0.id, timestamp: $0.timestamp, activeElapsedSeconds: $0.second, targetWatts: $0.target,
                      actualWatts: $0.actual, heartRateBpm: $0.heartRate)
      }
    )
  }
}

/// Holds at most one ride. A serial queue keeps writes and removal in order and off the main thread.
nonisolated final class RideCheckpointStore: Sendable {
  private let url: URL
  private let queue = DispatchQueue(label: "jsn.im.EzErg.ride-checkpoint", qos: .utility)
  private static let logger = Logger(subsystem: "jsn.im.EzErg", category: "RideCheckpoint")

  init(url: URL = .applicationSupportDirectory.appending(path: "ActiveWorkout.json")) {
    self.url = url
  }

  /// `waits` returns only once the file is written, for moments when the app may be about to be suspended.
  func save(_ checkpoint: RideCheckpoint, waits: Bool = false) {
    let work: @Sendable () -> Void = { [url] in
      do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(checkpoint).write(to: url, options: .atomic)
      } catch {
        Self.logger.error("Could not write the ride checkpoint: \(error.localizedDescription)")
      }
    }
    if waits { queue.sync(execute: work) } else { queue.async(execute: work) }
  }

  /// Throws when the file exists but cannot be read now. An unreadable format is set aside, never deleted.
  func load() throws -> RideCheckpoint? {
    try queue.sync {
      guard FileManager.default.fileExists(atPath: url.path) else { return nil }
      let data = try Data(contentsOf: url)
      do {
        return try JSONDecoder().decode(RideCheckpoint.self, from: data)
      } catch {
        let aside = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try FileManager.default.moveItem(at: url, to: aside)
        Self.logger.error("Set aside an unreadable ride checkpoint: \(error.localizedDescription)")
        return nil
      }
    }
  }

  func clear() {
    queue.sync { try? FileManager.default.removeItem(at: url) }
  }
}
