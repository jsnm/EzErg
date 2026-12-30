import SwiftData
import SwiftUI

struct HomeView: View {
  @Environment(\.modelContext) private var modelContext
  @Environment(\.openURL) private var openURL
  @Query(sort: \WorkoutTemplate.createdAt) private var templates: [WorkoutTemplate]
  @Query private var settings: [AppSettings]
  @State private var isConnectionDetailsPresented = false
  @State private var pendingDeletion: WorkoutTemplate?
  @State private var templateError: String?
  @State private var selectedTemplate: WorkoutTemplate?
  @State private var editingTemplate: WorkoutTemplate?

  @ObservedObject var trainerManager: TrainerManager
  let sessionCoordinator: WorkoutSessionCoordinator

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 14) {
          if isConnected {
            connectedBadgeCard
            presetsCard
          } else {
            connectionCard
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
      }
      .background(EzTheme.background.ignoresSafeArea())
      .navigationTitle("Workout")
      // Declared outside the preset list so losing the trainer mid-workout keeps the workout on screen.
      .navigationDestination(item: $selectedTemplate) { template in
        if let settings = settings.first {
          WorkoutView(template: template, settings: settings, trainerManager: trainerManager, coordinator: sessionCoordinator)
        }
      }
      .navigationDestination(item: $editingTemplate) { template in
        BuilderView(editing: template)
      }
    }
    .sheet(isPresented: $isConnectionDetailsPresented) {
      NavigationStack {
        VStack(alignment: .leading, spacing: 16) {
          VStack(alignment: .leading, spacing: 4) {
            Text("Connected Device")
              .font(.caption.weight(.semibold))
              .foregroundStyle(.secondary)
            Text(trainerManager.connectedName ?? "Unknown Trainer")
              .font(.title3.weight(.semibold))
          }

          HStack {
            Text("Status")
              .font(.subheadline)
              .foregroundStyle(.secondary)
            Spacer()
            Text("Connected")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.green)
          }

          Button("Disconnect", role: .destructive) {
            trainerManager.disconnect()
            isConnectionDetailsPresented = false
          }
          .buttonStyle(.borderedProminent)
          .tint(.red)

          Spacer(minLength: 0)
        }
        .padding(20)
        .navigationTitle("Trainer")
        .toolbar {
          ToolbarItem(placement: .topBarTrailing) {
            Button("Done") {
              isConnectionDetailsPresented = false
            }
          }
        }
      }
      .presentationDetents([.medium])
    }
    .alert("Delete Workout?", isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })) {
      Button("Delete", role: .destructive) {
        guard let template = pendingDeletion else { return }
        do { try PersistenceManager(context: modelContext).deleteTemplate(template) }
        catch { templateError = error.localizedDescription }
        pendingDeletion = nil
      }
      Button("Cancel", role: .cancel) { pendingDeletion = nil }
    } message: { Text("Workout history will keep its saved snapshot.") }
  }

  private var connectionCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        if isBusy { ProgressView() }
        Text(connectionMessage)
          .font(.subheadline)
          .foregroundStyle(.secondary)
        Spacer(minLength: 0)
      }

      ForEach(trainerManager.discoveredTrainers) { trainer in
        Button { trainerManager.connect(to: trainer) } label: {
          HStack {
            Text(trainer.name).foregroundStyle(.primary)
            Spacer()
            Text("Connect").foregroundStyle(EzTheme.accent)
          }
          .padding(12)
          .frame(minHeight: 44)
          .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }

      Button(connectButtonTitle) { connectButtonTapped() }
        .buttonStyle(.borderedProminent)
        .tint(EzTheme.accent)
        .disabled([.poweredOff, .unsupported].contains(trainerManager.connectionState))
      if let error = trainerManager.errorMessage {
        Text(error).font(.footnote).foregroundStyle(.red)
      }
    }
    .ezCard()
  }

  private var connectedBadgeCard: some View {
    HStack {
      Spacer()
      Button {
        isConnectionDetailsPresented = true
      } label: {
        Label("Connected", systemImage: "checkmark.circle.fill")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.green)
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
          .background(.green.opacity(0.15), in: Capsule())
      }
      .buttonStyle(.plain)
      Spacer()
    }
    .ezCard()
  }

  private var presetsCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Presets")
        .font(.headline)

      if templates.isEmpty {
        Text("No presets available")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      } else if !settings.isEmpty {
        VStack(spacing: 8) {
          ForEach(templates) { template in
            HStack {
              Button {
                sessionCoordinator.prepareForNewRun()
                selectedTemplate = template
              } label: {
              HStack {
                VStack(alignment: .leading, spacing: 3) {
                  Text(template.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                  Text(formatDuration(template.durationSeconds))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
              }
              .padding(.vertical, 8)
              .padding(.horizontal, 10)
              .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
              }
              .buttonStyle(.plain)
              if !template.isBuiltIn {
                Menu {
                  Button("Edit") { editingTemplate = template }
                  Button("Delete", role: .destructive) { pendingDeletion = template }
                } label: { Image(systemName: "ellipsis.circle") }
              } else {
                Text("Built-in").font(.caption2).foregroundStyle(.secondary)
              }
            }
          }
          if let templateError { Text(templateError).font(.footnote).foregroundStyle(.red) }
        }
      } else {
        Text("Missing app settings. Open Settings and set FTP.")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
    }
    .ezCard()
  }

  private var isConnected: Bool {
    trainerManager.connectionState == .ready
  }

  private var isConnecting: Bool {
    [.connecting, .discovering, .acquiringControl, .reconnecting].contains(trainerManager.connectionState)
  }

  private var isBusy: Bool { isConnecting || trainerManager.connectionState == .scanning }

  private var connectionMessage: String {
    let name = trainerManager.connectedName ?? "your trainer"
    switch trainerManager.connectionState {
    case .scanning:
      return trainerManager.discoveredTrainers.isEmpty ? "Looking for trainers…" : "Choose your trainer."
    case .connecting, .discovering, .acquiringControl:
      return "Connecting to \(name)…"
    case .reconnecting:
      return "Reconnecting to \(name)…"
    case .unauthorized:
      return "EzErg needs Bluetooth to connect to your trainer. Allow it in Settings."
    case .poweredOff:
      return "Bluetooth is off. Turn it on to connect your trainer."
    case .unsupported:
      return "Bluetooth is unavailable on this device."
    default:
      return trainerManager.discoveredTrainers.isEmpty ? "Connect your trainer to start a workout." : "Choose your trainer."
    }
  }

  private var connectButtonTitle: String {
    if isConnecting { return "Cancel" }
    switch trainerManager.connectionState {
    case .scanning:
      return "Cancel Scan"
    case .unauthorized:
      return "Open Settings"
    default:
      return trainerManager.discoveredTrainers.isEmpty && trainerManager.connectionState != .error ? "Find Trainers" : "Scan Again"
    }
  }

  private func connectButtonTapped() {
    if isConnecting { trainerManager.disconnect(); return }
    switch trainerManager.connectionState {
    case .scanning:
      trainerManager.stopScan()
    case .unauthorized:
      if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    default:
      trainerManager.startScan()
    }
  }

  private func formatDuration(_ seconds: Int) -> String {
    let minutes = max(0, seconds) / 60
    return "\(minutes) min"
  }
}
