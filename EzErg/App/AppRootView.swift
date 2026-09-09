import SwiftUI
import SwiftData

struct AppRootView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var trainerManager: TrainerManager
    @StateObject private var sessionCoordinator: WorkoutSessionCoordinator
    @State private var storageError: String?
    private let versionText = Bundle.main.appVersionDisplay

    init() {
        let trainer = TrainerManager()
        _trainerManager = StateObject(wrappedValue: trainer)
        _sessionCoordinator = StateObject(wrappedValue: WorkoutSessionCoordinator(trainer: trainer))
    }

    var body: some View {
        TabView {
            HomeView(trainerManager: trainerManager, sessionCoordinator: sessionCoordinator)
                .tabItem {
                    Label("Workout", systemImage: "figure.indoor.cycle")
                }

            BuilderView()
                .tabItem {
                    Label("Builder", systemImage: "square.grid.3x2")
                }

            HistoryView()
                .tabItem {
                    Label("History", systemImage: "clock")
                }

            SettingsView()
                .tabItem {
                    Label("Settings", systemImage: "gear")
                }
        }
        .tint(EzTheme.accent)
        .overlay(alignment: .bottomTrailing) {
            Text(versionText)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(EzTheme.cardBackground, in: Capsule())
                .padding(.trailing, 12)
                .padding(.bottom, 56)
                .allowsHitTesting(false)
        }
        .safeAreaInset(edge: .top) {
            if let storageError {
                VStack {
                    Text("Unable to Prepare Saved Data").font(.headline)
                    Text(storageError).font(.footnote)
                    Button("Retry") { prepareStorage() }
                }
                .padding()
                .background(.regularMaterial)
            }
        }
        .task {
            sessionCoordinator.configure(context: modelContext)
            prepareStorage()
        }
        .onChange(of: scenePhase) { _, phase in
            sessionCoordinator.handleScenePhase(phase)
        }
    }
    private func prepareStorage() {
        do {
            let persistence = PersistenceManager(context: modelContext)
            _ = try persistence.ensureSettings()
            try persistence.seedTemplatesIfNeeded()
            storageError = nil
        } catch {
            storageError = error.localizedDescription
        }
    }
}

private extension Bundle {
    var appVersionDisplay: String {
        let version = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "v\(version) (\(build))"
    }
}
