import Foundation

enum TargetMode: String, Codable, CaseIterable {
  case percentFtp
  case absoluteWatts
}

enum SessionStatus: String, Codable, CaseIterable {
  case completed
  case stopped
}
