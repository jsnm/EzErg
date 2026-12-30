import SwiftUI
import SwiftData

struct AppRootView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var trainerManager: TrainerManager
    @StateObject private var sessionCoordinator: WorkoutSessionCoordinator
    @State private var storageError: String?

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
        .alert("Workout Recovered", isPresented: Binding(
            get: { sessionCoordinator.recoveredWorkoutName != nil },
            set: { if !$0 { sessionCoordinator.recoveredWorkoutName = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("EzErg closed during \(sessionCoordinator.recoveredWorkoutName ?? "a workout"). The part you rode is saved in History.")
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
            try sessionCoordinator.recoverInterruptedRide()
            storageError = nil
        } catch {
            storageError = error.localizedDescription
        }
    }
}
