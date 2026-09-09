import Foundation
import SwiftData

@Model
final class WorkoutSession {
  var id: UUID
  var templateId: UUID?
  var name: String
  var startedAt: Date
  var endedAt: Date?
  var status: SessionStatus
  var ftpWatts: Int
  var intensityMultiplier: Double
  var blockSizeSeconds: Int
  var durationSeconds: Int
  var plannedDurationSeconds: Int?
  var targetMode: TargetMode
  @Attribute(originalName: "targets")
  var targetsBlob: Data = Data()
  var targets: [Double] {
    get { TargetDataCoder.decode(targetsBlob) }
    set { targetsBlob = TargetDataCoder.encode(newValue) }
  }
  @Relationship(deleteRule: .cascade) var summary: WorkoutSummary?
  @Relationship(deleteRule: .cascade) var samples: [WorkoutSample]

  init(
    id: UUID = UUID(),
    templateId: UUID? = nil,
    name: String,
    startedAt: Date,
    endedAt: Date? = nil,
    status: SessionStatus,
    ftpWatts: Int,
    intensityMultiplier: Double,
    blockSizeSeconds: Int = 30,
    durationSeconds: Int,
    plannedDurationSeconds: Int? = nil,
    targetMode: TargetMode,
    targets: [Double],
    summary: WorkoutSummary? = nil,
    samples: [WorkoutSample] = []
  ) {
    self.id = id
    self.templateId = templateId
    self.name = name
    self.startedAt = startedAt
    self.endedAt = endedAt
    self.status = status
    self.ftpWatts = ftpWatts
    self.intensityMultiplier = intensityMultiplier
    self.blockSizeSeconds = blockSizeSeconds
    self.durationSeconds = durationSeconds
    self.plannedDurationSeconds = plannedDurationSeconds
    self.targetMode = targetMode
    self.targetsBlob = TargetDataCoder.encode(targets)
    self.summary = summary
    self.samples = samples
  }
}
