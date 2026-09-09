import Foundation
import SwiftData

@Model
final class WorkoutSample {
  var id: UUID
  var timestamp: Date
  var activeElapsedSeconds: Int = 0
  var targetWatts: Int
  var actualWatts: Int
  var isPowerAvailable: Bool = true
  var heartRateBpm: Int?

  init(
    id: UUID = UUID(),
    timestamp: Date,
    activeElapsedSeconds: Int = 0,
    targetWatts: Int,
    actualWatts: Int?,
    heartRateBpm: Int? = nil
  ) {
    self.id = id
    self.timestamp = timestamp
    self.activeElapsedSeconds = activeElapsedSeconds
    self.targetWatts = targetWatts
    self.actualWatts = actualWatts ?? 0
    self.isPowerAvailable = actualWatts != nil
    self.heartRateBpm = heartRateBpm
  }
}
