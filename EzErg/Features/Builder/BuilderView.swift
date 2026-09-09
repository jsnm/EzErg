import SwiftData
import SwiftUI

struct BuilderView: View {
  @Environment(\.modelContext) private var modelContext
  @Environment(\.dismiss) private var dismiss
  @Query private var settingsList: [AppSettings]
  private let editingTemplate: WorkoutTemplate?
  @State private var workoutName: String
  @State private var durationMinutes: Int
  @State private var targetMode: TargetMode
  @State private var targets: [Double]
  @State private var palette: [Double] = []
  @State private var saveStatus: String?
  @State private var pendingTemplate: WorkoutTemplate?
  @State private var editingPaletteIndex: Int?
  @State private var paletteEditorValue = 0.7

  private let durationOptions = [20, 30, 45, 60]
  private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 6)

  init(editing template: WorkoutTemplate? = nil) {
    editingTemplate = template
    _workoutName = State(initialValue: template?.name ?? "Custom Workout")
    _durationMinutes = State(initialValue: max(1, (template?.durationSeconds ?? 1_200) / 60))
    _targetMode = State(initialValue: template?.targetMode ?? .percentFtp)
    _targets = State(initialValue: template?.targets ?? Array(repeating: 0.7, count: 40))
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          TextField("Workout name", text: $workoutName).textFieldStyle(.roundedBorder).disabled(pendingTemplate != nil)
          Picker("Duration", selection: $durationMinutes) {
            ForEach(durationOptions, id: \.self) { Text("\($0) min").tag($0) }
          }
          .pickerStyle(.segmented)
          .disabled(pendingTemplate != nil)
          Picker("Target units", selection: $targetMode) {
            Text("% FTP").tag(TargetMode.percentFtp)
            Text("Watts").tag(TargetMode.absoluteWatts)
          }
          .pickerStyle(.segmented)
          .disabled(pendingTemplate != nil)

          Text("Tap a block to cycle targets. Hold a palette value to edit it.")
            .font(.subheadline).foregroundStyle(.secondary)

          ScrollView(.horizontal) {
            HStack {
              ForEach(palette.indices, id: \.self) { index in
                Button(display(palette[index])) { applyPaletteValue(palette[index]) }
                  .buttonStyle(.bordered)
                  .onLongPressGesture { openPaletteEditor(index: index) }
                  .accessibilityLabel("Target palette \(display(palette[index]))")
              }
              Button { openPaletteEditor(index: nil) } label: { Image(systemName: "plus") }
                .buttonStyle(.bordered)
                .accessibilityLabel("Add target palette value")
            }
          }
          .disabled(pendingTemplate != nil)

          LazyVGrid(columns: columns, spacing: 6) {
            ForEach(targets.indices, id: \.self) { index in
              Button { cycleTarget(at: index) } label: {
                RoundedRectangle(cornerRadius: 6)
                  .fill(colorForTarget(targets[index]))
                  .frame(minHeight: 44)
                  .overlay(Text(display(targets[index])).font(.caption2).foregroundStyle(.white))
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Block \(index + 1), \(display(targets[index]))")
            }
          }
          .disabled(pendingTemplate != nil)

          if let validationMessage { Text(validationMessage).font(.footnote).foregroundStyle(.red) }
          Button(pendingTemplate == nil ? (editingTemplate == nil ? "Save Workout" : "Save Changes") : "Retry Save") { saveTemplate() }
            .buttonStyle(.borderedProminent)
            .disabled(validationMessage != nil)
          if let saveStatus { Text(saveStatus).font(.footnote).foregroundStyle(.secondary) }
        }
        .padding()
      }
      .navigationTitle(editingTemplate == nil ? "Builder" : "Edit Workout")
    }
    .onAppear { loadPalette() }
    .onChange(of: durationMinutes) { _, newValue in resizeTargets(to: newValue * 2); edited() }
    .onChange(of: targetMode) { old, new in convertTargets(from: old, to: new); edited() }
    .onChange(of: workoutName) { edited() }
    .sheet(isPresented: Binding(get: { editingPaletteIndex != nil }, set: { if !$0 { editingPaletteIndex = nil } })) {
      NavigationStack {
        Form {
          if targetMode == .percentFtp {
            Slider(value: $paletteEditorValue, in: 0.1...3, step: 0.05)
            Text("\(Int((paletteEditorValue * 100).rounded()))% FTP")
          } else {
            Stepper("\(Int(paletteEditorValue.rounded())) watts", value: $paletteEditorValue, in: 0...2_000, step: 5)
          }
          Button("Save Value") { savePaletteValue() }
        }
        .navigationTitle("Palette Target")
      }
      .presentationDetents([.medium])
    }
  }

  private var ftp: Int { settingsList.first?.ftpWatts ?? 250 }
  private var validationMessage: String? {
    let candidate = WorkoutTemplate(name: workoutName, durationSeconds: durationMinutes * 60, targetMode: targetMode, targets: targets)
    return candidate.validationMessage
  }

  private func loadPalette() {
    guard palette.isEmpty else { return }
    let stored = settingsList.first?.targetPalette ?? [0.55, 0.7, 0.85, 1, 1.2]
    palette = targetMode == .percentFtp ? stored : stored.map { ($0 * Double(ftp) / 5).rounded() * 5 }
  }

  private func resizeTargets(to count: Int) {
    let count = max(1, count)
    if targets.count < count { targets.append(contentsOf: repeatElement(palette.first ?? defaultTarget, count: count - targets.count)) }
    else if targets.count > count { targets.removeLast(targets.count - count) }
  }

  private var defaultTarget: Double { targetMode == .percentFtp ? 0.7 : Double(ftp) * 0.7 }
  private func cycleTarget(at index: Int) {
    let current = palette.firstIndex(where: { abs($0 - targets[index]) < 0.001 }) ?? -1
    targets[index] = palette[(current + 1) % max(1, palette.count)]
    edited()
  }
  private func applyPaletteValue(_ value: Double) {
    guard !targets.isEmpty else { return }
    targets[0] = value
    edited()
  }
  private func openPaletteEditor(index: Int?) {
    editingPaletteIndex = index ?? palette.count
    paletteEditorValue = index.map { palette[$0] } ?? defaultTarget
  }
  private func savePaletteValue() {
    guard let index = editingPaletteIndex else { return }
    let bounded = targetMode == .percentFtp ? min(max(paletteEditorValue, 0.1), 3) : min(max(paletteEditorValue, 0), 2_000)
    if index < palette.count { palette[index] = bounded } else { palette.append(bounded) }
    palette.sort()
    if let settings = settingsList.first {
      settings.targetPalette = targetMode == .percentFtp ? palette : palette.map { $0 / Double(max(1, ftp)) }
      try? modelContext.save()
    }
    editingPaletteIndex = nil
    edited()
  }
  private func convertTargets(from old: TargetMode, to new: TargetMode) {
    guard old != new else { return }
    if new == .absoluteWatts { targets = targets.map { ($0 * Double(ftp) / 5).rounded() * 5 }; palette = palette.map { ($0 * Double(ftp) / 5).rounded() * 5 } }
    else { targets = targets.map { $0 / Double(max(1, ftp)) }; palette = palette.map { $0 / Double(max(1, ftp)) } }
  }
  private func saveTemplate() {
    let template = pendingTemplate ?? editingTemplate ?? WorkoutTemplate(name: workoutName, durationSeconds: durationMinutes * 60, targetMode: targetMode, targets: targets)
    template.name = workoutName.trimmingCharacters(in: .whitespacesAndNewlines)
    template.durationSeconds = durationMinutes * 60
    template.targetMode = targetMode
    template.targets = targets
    pendingTemplate = template
    do {
      try PersistenceManager(context: modelContext).saveTemplate(template)
      pendingTemplate = nil
      saveStatus = "Saved"
      if editingTemplate != nil { dismiss() }
    } catch { saveStatus = "Could not save workout. Retry. \(error.localizedDescription)" }
  }
  private func edited() { saveStatus = nil }
  private func display(_ value: Double) -> String { targetMode == .percentFtp ? "\(Int((value * 100).rounded()))%" : "\(Int(value.rounded()))W" }
  private func colorForTarget(_ value: Double) -> Color {
    let ratio = targetMode == .percentFtp ? value : value / Double(max(1, ftp))
    switch ratio {
    case ..<0.7: return Color.blue
    case ..<0.9: return Color.green
    case ..<1.05: return Color.orange
    default: return Color.red
    }
  }
}
