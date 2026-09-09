import Foundation
import SwiftData

@Model
final class WorkoutSummary {
  var avgPower: Int
  var maxPower: Int
  var avgHr: Int?
  var maxHr: Int?
  var compliancePercent: Double

  init(
    avgPower: Int,
    maxPower: Int,
    avgHr: Int? = nil,
    maxHr: Int? = nil,
    compliancePercent: Double
  ) {
    self.avgPower = avgPower
    self.maxPower = maxPower
    self.avgHr = avgHr
    self.maxHr = maxHr
    self.compliancePercent = compliancePercent
  }
}
