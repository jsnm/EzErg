import Foundation
import SwiftData

@Model
final class AppSettings {
  static let ftpRange = 50...600

  var ftpWatts: Int
  var defaultTargetMode: TargetMode
  var audioCuesEnabled: Bool
  var targetPaletteBlob: Data = TargetDataCoder.encode([0.55, 0.7, 0.85, 1.0, 1.2])
  var targetPalette: [Double] {
    get { (try? TargetDataCoder.decodeValidated(targetPaletteBlob)) ?? [0.55, 0.7, 0.85, 1.0, 1.2] }
    set { targetPaletteBlob = TargetDataCoder.encode(newValue) }
  }

  init(ftpWatts: Int = 250, defaultTargetMode: TargetMode = .percentFtp, audioCuesEnabled: Bool = true) {
    self.ftpWatts = ftpWatts
    self.defaultTargetMode = defaultTargetMode
    self.audioCuesEnabled = audioCuesEnabled
  }
}
