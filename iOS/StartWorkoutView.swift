import SwiftUI
import RitmoCore

/// Scelta dell'allenamento sull'iPhone: lo avvia sull'Apple Watch, che poi guida
/// la corsa con voce e vibrazioni.
struct StartWorkoutView: View {
    @Environment(SettingsStore.self) private var settingsStore
    @Environment(HealthService.self) private var health

    @State private var selectedGoal: WorkoutGoal?
    @State private var startingGoal: WorkoutGoal?
    @State private var startedGoal: WorkoutGoal?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let startedGoal {
                    Section {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Allenamento avviato sul Watch")
                                    .font(.headline)
                                Text("\(startedGoal.title). Guarda il polso: il coach ti parla da lì. Per mettere in pausa o finire usa il Watch.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "applewatch.radiowaves.left.and.right")
                                .foregroundStyle(.green)
                        }
                    }
                }

                Section {
                    ForEach(WorkoutGoal.allCases) { goal in
                        Button {
                            selectedGoal = goal
                        } label: {
                            row(for: goal)
                        }
                        .disabled(startingGoal != nil)
                    }
                } header: {
                    Text("Scegli l'allenamento")
                } footer: {
                    Text("Tieni il Watch al polso e sbloccato. Stato del Watch: \(settingsStore.watchStatus).")
                }
            }
            .navigationTitle("Allenamento")
            .confirmationDialog(
                selectedGoal.map { "Avviare \($0.title) sul Watch?" } ?? "",
                isPresented: confirmationBinding,
                titleVisibility: .visible,
                presenting: selectedGoal
            ) { goal in
                Button("Avvia sul Watch") {
                    Task { await start(goal) }
                }
                Button("Annulla", role: .cancel) {}
            } message: { goal in
                Text("Obiettivo: \(goal.targetDescription(for: settingsStore.settings.profile))")
            }
            .alert("Avvio non riuscito", isPresented: errorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func row(for goal: WorkoutGoal) -> some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(goal.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(goal.detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(goal.targetDescription(for: settingsStore.settings.profile))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: goal.symbolName)
                    .foregroundStyle(.red)
            }
            Spacer()
            if startingGoal == goal {
                ProgressView()
            } else {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
    }

    private func start(_ goal: WorkoutGoal) async {
        startingGoal = goal
        defer { startingGoal = nil }
        settingsStore.sendStartRequest(for: goal)
        do {
            try await health.startWatchWorkout(for: goal)
            startedGoal = goal
        } catch {
            startedGoal = nil
            errorMessage = "Non riesco ad aprire RitmoCoach sul Watch (\(error.localizedDescription)). Controlla che il Watch sia al polso, sbloccato e vicino all'iPhone, poi riprova."
        }
    }

    private var confirmationBinding: Binding<Bool> {
        Binding(
            get: { selectedGoal != nil },
            set: { if !$0 { selectedGoal = nil } }
        )
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }
}
