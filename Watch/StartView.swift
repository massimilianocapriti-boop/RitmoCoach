import SwiftUI
import RitmoCore

/// Scelta dell'allenamento, con l'obiettivo cardiaco calcolato sul profilo.
struct StartView: View {
    @Environment(WorkoutManager.self) private var workoutManager
    @Environment(WatchSettingsStore.self) private var settingsStore

    var body: some View {
        NavigationStack {
            List {
                ForEach(WorkoutGoal.allCases) { goal in
                    Button {
                        Task {
                            await workoutManager.start(goal: goal, settings: settingsStore.settings)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(goal.title, systemImage: goal.symbolName)
                                .font(.headline)
                            Text(goal.targetDescription(for: settingsStore.settings.profile))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("RitmoCoach")
        }
        .task {
            await workoutManager.requestAuthorization()
        }
        .alert("Attenzione", isPresented: errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(workoutManager.errorMessage ?? "")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { workoutManager.errorMessage != nil },
            set: { if !$0 { workoutManager.clearError() } }
        )
    }
}
