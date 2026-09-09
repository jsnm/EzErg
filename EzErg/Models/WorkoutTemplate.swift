import Foundation
import SwiftData

@Model
final class WorkoutTemplate {
  static let minimumTargetWatts = 0
  static let maximumTargetWatts = 2_000
  static let percentTargetRange = 0.1...3.0

  var id: UUID
  var name: String
  var createdAt: Date
  var blockSizeSeconds: Int
  var durationSeconds: Int
  var targetMode: TargetMode
  var isBuiltIn: Bool = false
  @Attribute(originalName: "targets")
  var targetsBlob: Data = Data()
  var targets: [Double] {
    get { TargetDataCoder.decode(targetsBlob) }
    set { targetsBlob = TargetDataCoder.encode(newValue) }
  }

  var validationMessage: String? {
    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return "Enter a workout name."
    }
    guard durationSeconds > 0, blockSizeSeconds > 0 else {
      return "Workout and block durations must be positive."
    }
    let expectedCount = Int(ceil(Double(durationSeconds) / Double(blockSizeSeconds)))
    guard targets.count == expectedCount else {
      return "The workout needs exactly \(expectedCount) target blocks."
    }
    guard targets.allSatisfy({ $0.isFinite }) else {
      return "Every target must be a finite number."
    }
    switch targetMode {
    case .percentFtp:
      guard targets.allSatisfy(Self.percentTargetRange.contains) else {
        return "Percent targets must be between 10% and 300% FTP."
      }
    case .absoluteWatts:
      guard targets.allSatisfy({ $0 >= Double(Self.minimumTargetWatts) && $0 <= Double(Self.maximumTargetWatts) }) else {
        return "Watt targets must be between 0 and 2,000 watts."
      }
    }
    return nil
  }

  init(
    id: UUID = UUID(),
    name: String,
    createdAt: Date = Date(),
    blockSizeSeconds: Int = 30,
    durationSeconds: Int,
    targetMode: TargetMode,
    targets: [Double],
    isBuiltIn: Bool = false
  ) {
    self.id = id
    self.name = name
    self.createdAt = createdAt
    self.blockSizeSeconds = blockSizeSeconds
    self.durationSeconds = durationSeconds
    self.targetMode = targetMode
    self.targetsBlob = TargetDataCoder.encode(targets)
    self.isBuiltIn = isBuiltIn
  }
}
