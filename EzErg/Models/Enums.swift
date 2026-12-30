import Foundation

nonisolated enum TargetMode: String, Codable, CaseIterable {
  case percentFtp
  case absoluteWatts
}

nonisolated enum SessionStatus: String, Codable, CaseIterable {
  case completed
  case stopped
}
