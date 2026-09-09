import SwiftUI

enum EzTheme {
  static let background = Color(uiColor: .systemGroupedBackground)
  static let cardBackground = Color(uiColor: .secondarySystemGroupedBackground)
  static let cardStroke = Color.primary.opacity(0.08)
  static let accent = Color.blue
}

struct EzCard: ViewModifier {
  func body(content: Content) -> some View {
    content
      .padding(16)
      .background(
        RoundedRectangle(cornerRadius: 18, style: .continuous)
          .fill(EzTheme.cardBackground)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 18, style: .continuous)
          .stroke(EzTheme.cardStroke, lineWidth: 1)
      )
  }
}

extension View {
  func ezCard() -> some View {
    modifier(EzCard())
  }
}

struct MetricTile: View {
  let title: String
  let value: String
  var valueColor: Color = .primary

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title.uppercased())
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
      Text(value)
        .font(.title3.monospacedDigit().weight(.semibold))
        .foregroundStyle(valueColor)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
