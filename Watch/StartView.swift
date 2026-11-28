import SwiftUI
import RitmoCore

/// Scelta dell'allenamento: quelli creati sull'iPhone e quelli pronti, con
/// l'obiettivo cardiaco calcolato sul profilo.
struct StartView: View {
    @Environment(WorkoutManager.self) private var workoutManager
    @Environment(WatchSettingsStore.self) private var settingsStore
    @AppStorage("ritmocoach.onTreadmill") private var onTreadmill = false

    var body: some View {
        let settings = settingsStore.settings

        NavigationStack {
            List {
                Section {
                    Toggle(isOn: $onTreadmill) {
                        Label("Tapis roulant", systemImage: "figure.run.treadmill")
                    }
                } footer: {
                    if onTreadmill {
                        Text(treadmillFooter(settings.treadmill))
                    }
                }

                if !settings.customWorkouts.isEmpty {
                    Section("I miei allenamenti") {
                        ForEach(settings.customWorkouts) { workout in
                            startButton(.custom(workout), settings: settings)
                        }
                    }
                }

                Section("Allenamenti pronti") {
                    ForEach(WorkoutGoal.allCases) { goal in
                        startButton(.preset(goal), settings: settings)
                    }
                }

                if settings.customWorkouts.isEmpty {
                    Section {
                        Text("Puoi creare allenamenti tuoi sull'iPhone: scheda Allenamento → Crea un allenamento.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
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

    private func startButton(_ workout: WorkoutChoice, settings: AppSettings) -> some View {
        Button {
            Task {
                await workoutManager.start(workout, settings: settings, onTreadmill: onTreadmill)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Label(workout.title, systemImage: workout.symbolName)
                    .font(.headline)
                Text(workout.targetDescription(for: settings.profile))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private func treadmillFooter(_ treadmill: TreadmillPreferences) -> String {
        let start = treadmill.autoSpeed
            ? "Velocità automatica fino a \(RitmoFormat.speed(treadmill.maxSpeed))."
            : "Il Watch legge velocità e distanza."
        return start + " Chiudi KS Fit sull'iPhone e avvia il nastro in modalità manuale."
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { workoutManager.errorMessage != nil },
            set: { if !$0 { workoutManager.clearError() } }
        )
    }
}
