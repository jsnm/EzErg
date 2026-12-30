import SwiftUI

struct WorkoutView: View {
  let template: WorkoutTemplate
  let settings: AppSettings
  @State private var intensity: Double
  @ObservedObject private var coordinator: WorkoutSessionCoordinator
  @ObservedObject private var engine: WorkoutEngine
  @ObservedObject private var healthManager: HealthManager
  @ObservedObject private var trainerManager: TrainerManager
  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var sessionSave: SessionSaveState
  @State private var isIntensityPopoverPresented = false
  @State private var isEndWorkoutConfirmationPresented = false
  /// Back leaves the screen after ending the workout; Stop stays to show the result.
  @State private var leavesAfterEnding = false
  @State private var isOverridePresented = false
  @State private var overrideWatts = 200

  init(
    template: WorkoutTemplate,
    settings: AppSettings,
    intensity: Double = 1.0,
    trainerManager: TrainerManager,
    coordinator: WorkoutSessionCoordinator
  ) {
    self.template = template
    self.settings = settings
    _intensity = State(initialValue: intensity)
    _trainerManager = ObservedObject(wrappedValue: trainerManager)
    _coordinator = ObservedObject(wrappedValue: coordinator)
    _healthManager = ObservedObject(wrappedValue: coordinator.healthManager)
    _engine = ObservedObject(wrappedValue: coordinator.engine)
    _sessionSave = ObservedObject(wrappedValue: coordinator.saveState)
  }

  var body: some View {
    ScrollView {
      VStack(spacing: 14) {
        if isWorkoutActive, let warning = trainerManager.commandWarning {
          Label(warning, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .ezCard()
        }

        heroCard

        TargetProfileGraph(
          template: template,
          ftpWatts: engine.startedAt == nil ? settings.ftpWatts : engine.startFtpWatts,
          intensity: intensity,
          elapsedSeconds: engine.elapsedSeconds,
          currentTargetWatts: engine.currentTargetWatts,
          currentActualWatts: trainerManager.currentPowerWatts,
          samples: engine.samples
        )
        .ezCard()

        statsCard

        controlsCard

        if let errorMessage = sessionSave.errorMessage {
          VStack(alignment: .leading, spacing: 8) {
            Text("Workout Not Saved").font(.headline)
            Text("Keep this workout open and retry saving before starting another run.")
            Text(errorMessage).font(.footnote)
            Button("Retry Save") {
              coordinator.retrySave()
            }
          }
          .ezCard()
        }
        if let validationMessage = coordinator.validationMessage {
          Text(validationMessage)
            .font(.footnote)
            .foregroundStyle(.red)
            .ezCard()
        }
      }
      .padding(16)
    }
    .safeAreaInset(edge: .top) {
      if isWorkoutActive, let notice = trainerManager.connectionState.workoutNotice {
        trainerNotice(notice)
      }
    }
    .background(EzTheme.background.ignoresSafeArea())
    .navigationTitle(template.name)
    .navigationBarBackButtonHidden(true)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        Button {
          handleBackTapped()
        } label: {
          Label("Back", systemImage: "chevron.backward")
            .labelStyle(.titleAndIcon)
        }
      }
    }
    .confirmationDialog(
      "End workout?",
      isPresented: $isEndWorkoutConfirmationPresented,
      titleVisibility: .visible
    ) {
      Button("End Workout", role: .destructive) {
        endWorkout()
      }
      Button("Keep Going", role: .cancel) {}
    } message: {
      Text("This will stop the workout and save the session to history.")
    }
    .onChange(of: intensity) { _, newValue in
      engine.updateIntensity(newValue)
    }
  }

  private func trainerNotice(_ notice: TrainerManager.WorkoutNotice) -> some View {
    HStack(spacing: 12) {
      if notice.isReconnecting {
        ProgressView()
      } else {
        Image(systemName: "exclamationmark.triangle.fill")
          .foregroundStyle(.orange)
          .accessibilityHidden(true)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(notice.title)
          .font(.subheadline.weight(.semibold))
        if engine.state == .running {
          Text("The workout clock is still running.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 0)
      if notice.canRetry {
        Button("Reconnect") { trainerManager.reconnect() }
          .buttonStyle(.borderedProminent)
          .fixedSize()
      }
    }
    .padding(12)
    .background(EzTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.orange, lineWidth: 1.5))
    .padding(.horizontal, 16)
    .padding(.bottom, 8)
  }

  private var heroCard: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Live Power")
          .font(.headline)
        Spacer()
        Text(stateLabel)
          .font(.caption.monospacedDigit())
          .foregroundStyle(.secondary)
      }

      HStack(alignment: .lastTextBaseline, spacing: 24) {
        VStack(alignment: .leading, spacing: 2) {
          Text("TARGET")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
          Text("\(engine.currentTargetWatts)")
            .font(.system(size: 56, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.primary)
          Text("watts")
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        VStack(alignment: .leading, spacing: 2) {
          Text("ACTUAL")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
          Text(actualPowerDisplay)
            .font(.system(size: 38, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.blue)
          Text("watts")
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        Spacer(minLength: 0)
      }

      ProgressView(value: Double(engine.elapsedSeconds), total: Double(template.durationSeconds))
        .progressViewStyle(.linear)
        .tint(.blue)
    }
    .ezCard()
  }

  private var statsCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Metrics")
        .font(.headline)

      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
        MetricTile(title: "Time Left", value: formatTime(engine.remainingSeconds))
        MetricTile(title: "Interval", value: "\(engine.currentBlockIndex + 1)/\(max(1, template.targets.count))")
        MetricTile(title: "Heart Rate", value: hrDisplay)
        MetricTile(title: "Cadence", value: cadenceDisplay)
      }
      Text(healthManager.sourceLabel)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .ezCard()
  }

  private var controlsCard: some View {
    VStack(spacing: 14) {
      Button {
        isIntensityPopoverPresented.toggle()
      } label: {
        HStack(spacing: 6) {
          Text("Intensity \(String(format: "%.2f", intensity))x")
            .font(.subheadline.monospacedDigit())
          Image(systemName: "slider.horizontal.3")
            .font(.footnote.weight(.semibold))
        }
        .foregroundStyle(.secondary)
      }
      .buttonStyle(.plain)
      .popover(isPresented: $isIntensityPopoverPresented, arrowEdge: .top) {
        VStack(alignment: .leading, spacing: 12) {
          HStack {
            Text("Intensity")
              .font(.headline)
            Spacer()
            Text(String(format: "%.2fx", intensity))
              .font(.headline.monospacedDigit())
          }

          Slider(value: $intensity, in: 0.85...1.2, step: 0.01)
            .tint(EzTheme.accent)

          HStack {
            Text("0.85x")
              .font(.caption)
              .foregroundStyle(.secondary)
            Spacer()
            Text("1.20x")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          HStack {
            ForEach([0.85, 0.90, 1.00, 1.05], id: \.self) { value in
              Button(String(format: "%.2f", value)) { intensity = value }
                .buttonStyle(.bordered)
            }
          }
        }
        .padding()
        .frame(width: 280)
      }

      Button(engine.overrideWatts == nil ? "Set Watt Override" : "Override: \(engine.overrideWatts!)W") {
        overrideWatts = engine.overrideWatts ?? max(0, engine.currentTargetWatts)
        isOverridePresented = true
      }
      .buttonStyle(.bordered)
      .popover(isPresented: $isOverridePresented) {
        VStack(spacing: 12) {
          Text("Watt Override").font(.headline)
          Stepper("\(overrideWatts) watts", value: $overrideWatts, in: 0...WorkoutTemplate.maximumTargetWatts, step: 5)
          Button("Apply") { engine.setOverrideWatts(overrideWatts); isOverridePresented = false }
            .buttonStyle(.borderedProminent)
          if engine.overrideWatts != nil {
            Button("Return to Plan") { engine.setOverrideWatts(nil); isOverridePresented = false }
          }
        }
        .padding()
        .frame(width: 280)
      }

      HStack(spacing: 12) {
        Button("Start") {
          coordinator.start(template: template, ftpWatts: settings.ftpWatts, intensity: intensity, audioCues: settings.audioCuesEnabled)
        }
        .buttonStyle(.borderedProminent)
        .tint(EzTheme.accent)
        .disabled(engine.state == .running || engine.state == .paused || sessionSave.hasUnsavedSession || !trainerManager.isReady)

        Button(engine.state == .paused ? "Resume" : "Pause") {
          if engine.state == .paused {
            engine.resume()
          } else {
            engine.pause()
          }
        }
        .buttonStyle(.bordered)
        .disabled(engine.state == .idle || engine.state == .completed || engine.state == .stopped)

        Button("Stop") {
          leavesAfterEnding = false
          isEndWorkoutConfirmationPresented = true
        }
        .buttonStyle(.bordered)
        .tint(.red)
        .disabled(engine.state == .idle || engine.state == .completed || engine.state == .stopped)
      }
    }
    .ezCard()
  }

  private var stateLabel: String {
    switch engine.state {
    case .idle:
      return "Idle"
    case .running:
      return "Running"
    case .paused:
      return "Paused"
    case .completed:
      return "Completed"
    case .stopped:
      return "Stopped"
    }
  }

  private var hrDisplay: String {
    if let heartRate = healthManager.currentHeartRate {
      return "\(heartRate)"
    }

    return "--"
  }

  private var cadenceDisplay: String {
    if let cadence = trainerManager.currentCadenceRpm {
      return "\(cadence)"
    }
    return "--"
  }

  private var actualPowerDisplay: String {
    if let power = trainerManager.currentPowerWatts {
      return "\(power)"
    }
    return "--"
  }

  private func formatTime(_ seconds: Int) -> String {
    let clamped = max(0, seconds)
    let minutes = clamped / 60
    let remaining = clamped % 60
    return String(format: "%d:%02d", minutes, remaining)
  }

  private var isWorkoutActive: Bool {
    engine.state == .running || engine.state == .paused
  }

  private func handleBackTapped() {
    if isWorkoutActive {
      leavesAfterEnding = true
      isEndWorkoutConfirmationPresented = true
    } else if !sessionSave.hasUnsavedSession {
      dismiss()
    }
  }

  private func endWorkout() {
    if isWorkoutActive {
      coordinator.stop()
    }
    if leavesAfterEnding, !sessionSave.hasUnsavedSession { dismiss() }
  }

}

private struct TargetProfileGraph: View {
  let template: WorkoutTemplate
  let ftpWatts: Int
  let intensity: Double
  let elapsedSeconds: Int
  let currentTargetWatts: Int
  let currentActualWatts: Int?
  let samples: [WorkoutSample]

  private struct GraphData {
    let targets: [Int]
    let actual: [(second: Int, watts: Int)]
    let indicatorTarget: Int
    let indicatorActual: Int?
    let minimum: Int
    let maximum: Int
  }

  var body: some View {
    let data = prepareData()
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Target Profile")
          .font(.headline)
        Spacer()
        HStack(spacing: 10) {
          Text("T \(data.indicatorTarget)W")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.green)
          Text("A \(data.indicatorActual.map(String.init) ?? "--")W")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.blue)
        }
      }

      GeometryReader { geo in
        let width = max(1, geo.size.width)
        let height = max(1, geo.size.height)
        let indicatorX = progressX(width: width)
        let indicatorY = yPosition(for: data.indicatorTarget, height: height, data: data)

        ZStack {
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.primary.opacity(0.04))

          Path { path in
            for row in 0...3 {
              let y = (height / 3.0) * CGFloat(row)
              path.move(to: CGPoint(x: 0, y: y))
              path.addLine(to: CGPoint(x: width, y: y))
            }
          }
          .stroke(Color.primary.opacity(0.08), lineWidth: 1)

          targetPath(width: width, height: height, data: data)
            .stroke(.green, style: StrokeStyle(lineWidth: 2, lineJoin: .round))

          actualPath(width: width, height: height, data: data)
            .stroke(.blue, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

          Path { path in
            path.move(to: CGPoint(x: indicatorX, y: 0))
            path.addLine(to: CGPoint(x: indicatorX, y: height))
          }
          .stroke(.orange, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))

          Circle()
            .fill(.orange)
            .frame(width: 8, height: 8)
            .position(x: indicatorX, y: indicatorY)

          if let indicatorActualWatts = data.indicatorActual {
            Circle()
              .fill(.blue)
              .frame(width: 8, height: 8)
              .position(x: indicatorX, y: yPosition(for: indicatorActualWatts, height: height, data: data))
          }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      }
      .frame(height: 140)
    }
  }

  private func prepareData() -> GraphData {
    let blockTargets = template.targets.map {
      WorkoutEngine.effectiveTargetWatts(targetValue: $0, mode: template.targetMode, ftpWatts: ftpWatts, intensityMultiplier: intensity)
    }
    let blockSize = max(1, template.blockSizeSeconds)
    let duration = max(1, template.durationSeconds)
    var targets = (0...duration).map { second in
      guard !blockTargets.isEmpty else { return 0 }
      return blockTargets[min(max(0, second / blockSize), blockTargets.count - 1)]
    }
    let executed = samples.sorted { $0.activeElapsedSeconds < $1.activeElapsedSeconds }
    for (index, sample) in executed.enumerated() {
      let start = min(max(0, sample.activeElapsedSeconds), elapsedSeconds)
      let next = index + 1 < executed.count ? executed[index + 1].activeElapsedSeconds : elapsedSeconds + 1
      let end = min(max(start + 1, next), elapsedSeconds + 1)
      for second in start..<end where targets.indices.contains(second) { targets[second] = sample.targetWatts }
    }
    let actual: [(second: Int, watts: Int)] = samples.compactMap { sample in
      sample.isPowerAvailable ? (second: sample.activeElapsedSeconds, watts: sample.actualWatts) : nil
    }
    let indicatorTarget = currentTargetWatts > 0 ? currentTargetWatts : (targets.first ?? 0)
    let indicatorActual = currentActualWatts ?? actual.last?.watts
    var minimum = targets.min() ?? indicatorTarget
    var maximum = targets.max() ?? indicatorTarget
    for point in actual { minimum = min(minimum, point.watts); maximum = max(maximum, point.watts) }
    if let indicatorActual { minimum = min(minimum, indicatorActual); maximum = max(maximum, indicatorActual) }
    return GraphData(targets: targets, actual: actual, indicatorTarget: indicatorTarget, indicatorActual: indicatorActual, minimum: minimum, maximum: max(maximum, minimum + 1))
  }

  private func targetPath(width: CGFloat, height: CGFloat, data: GraphData) -> Path {
    var path = Path()
    guard !data.targets.isEmpty else { return path }

    let blockCount = data.targets.count
    for index in data.targets.indices {
      let x0 = width * CGFloat(index) / CGFloat(blockCount)
      let x1 = width * CGFloat(index + 1) / CGFloat(blockCount)
      let y = yPosition(for: data.targets[index], height: height, data: data)

      if index == 0 {
        path.move(to: CGPoint(x: x0, y: y))
      }

      path.addLine(to: CGPoint(x: x1, y: y))

      if index < blockCount - 1 {
        let nextY = yPosition(for: data.targets[index + 1], height: height, data: data)
        path.addLine(to: CGPoint(x: x1, y: nextY))
      }
    }

    return path
  }

  private func actualPath(width: CGFloat, height: CGFloat, data: GraphData) -> Path {
    var path = Path()
    guard !data.actual.isEmpty else { return path }

    let duration = max(1, template.durationSeconds)
    for (pointIndex, point) in data.actual.enumerated() {
      let seconds = min(max(point.second, 0), duration)
      let x = width * CGFloat(Double(seconds) / Double(duration))
      let y = yPosition(for: point.watts, height: height, data: data)

      if pointIndex == 0 {
        path.move(to: CGPoint(x: x, y: y))
      } else {
        path.addLine(to: CGPoint(x: x, y: y))
      }
    }

    return path
  }

  private func progressX(width: CGFloat) -> CGFloat {
    let duration = max(1, template.durationSeconds)
    let progress = min(max(Double(elapsedSeconds) / Double(duration), 0), 1)
    return width * CGFloat(progress)
  }

  private func yPosition(for watts: Int, height: CGFloat, data: GraphData) -> CGFloat {
    let span = max(1, data.maximum - data.minimum)
    let normalized = Double(watts - data.minimum) / Double(span)
    return height - (height * CGFloat(normalized))
  }
}
