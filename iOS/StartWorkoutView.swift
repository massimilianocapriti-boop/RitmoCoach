import SwiftUI
import RitmoCore

/// Scelta dell'allenamento sull'iPhone: lo avvia sull'Apple Watch, che poi guida
/// la corsa con voce e vibrazioni. Qui si creano anche gli allenamenti personalizzati.
struct StartWorkoutView: View {
    @Environment(SettingsStore.self) private var settingsStore
    @Environment(HealthService.self) private var health

    @State private var selected: WorkoutChoice?
    @State private var starting: WorkoutChoice?
    @State private var started: WorkoutChoice?
    @State private var errorMessage: String?
    @State private var showingTemplates = false
    @State private var editing: CustomWorkout?
    @AppStorage("ritmocoach.onTreadmill") private var onTreadmill = false

    var body: some View {
        let settings = settingsStore.settings

        NavigationStack {
            List {
                if let started {
                    Section {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Allenamento avviato sul Watch")
                                    .font(.headline)
                                Text("\(started.title). Guarda il polso: il coach ti parla da lì. Per mettere in pausa o finire usa il Watch.")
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
                    Toggle(isOn: $onTreadmill) {
                        Label("Sul tapis roulant", systemImage: "figure.run.treadmill")
                    }
                } footer: {
                    if onTreadmill {
                        Text(treadmillFooter)
                    }
                }

                Section {
                    ForEach(settings.customWorkouts) { workout in
                        Button {
                            selected = .custom(workout)
                        } label: {
                            row(for: .custom(workout), detail: nil, profile: settings.profile)
                        }
                        .disabled(starting != nil)
                        .swipeActions {
                            Button(role: .destructive) {
                                settingsStore.deleteCustomWorkout(id: workout.id)
                            } label: {
                                Label("Elimina", systemImage: "trash")
                            }
                            Button {
                                editing = workout
                            } label: {
                                Label("Modifica", systemImage: "pencil")
                            }
                            .tint(.blue)
                        }
                    }
                    Button {
                        showingTemplates = true
                    } label: {
                        Label("Crea un allenamento", systemImage: "plus.circle.fill")
                    }
                    .disabled(!settingsStore.canCreateCustomWorkout)
                } header: {
                    Text("I miei allenamenti")
                } footer: {
                    Text(customFooter)
                }

                Section {
                    ForEach(WorkoutGoal.allCases) { goal in
                        Button {
                            selected = .preset(goal)
                        } label: {
                            row(for: .preset(goal), detail: goal.detail, profile: settings.profile)
                        }
                        .disabled(starting != nil)
                    }
                } header: {
                    Text("Allenamenti pronti")
                } footer: {
                    Text("Tieni il Watch al polso e sbloccato. Stato del Watch: \(settingsStore.watchStatus).")
                }
            }
            .navigationTitle("Allenamento")
            .confirmationDialog(
                selected.map { "Avviare \($0.title) sul Watch?" } ?? "",
                isPresented: confirmationBinding,
                titleVisibility: .visible,
                presenting: selected
            ) { choice in
                Button("Avvia sul Watch") {
                    Task { await start(choice) }
                }
                if let workout = choice.customWorkout {
                    Button("Modifica") {
                        editing = workout
                    }
                    Button("Elimina", role: .destructive) {
                        settingsStore.deleteCustomWorkout(id: workout.id)
                    }
                }
                Button("Annulla", role: .cancel) {}
            } message: { choice in
                Text(dialogMessage(for: choice, profile: settings.profile))
            }
            .sheet(isPresented: $showingTemplates) {
                NavigationStack {
                    TemplatePickerView {
                        showingTemplates = false
                    }
                }
                .environment(settingsStore)
            }
            .sheet(item: $editing) { workout in
                NavigationStack {
                    CustomWorkoutEditorView(workout: workout, isNew: false) {
                        editing = nil
                    }
                }
                .environment(settingsStore)
            }
            .alert("Avvio non riuscito", isPresented: errorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private var treadmillFooter: String {
        let treadmill = settingsStore.settings.treadmill
        let speed = treadmill.autoSpeed
            ? "il Watch regola la velocità in base al battito, fino a \(RitmoFormat.speed(treadmill.maxSpeed))"
            : "il Watch legge velocità e distanza dal tapis roulant (velocità automatica spenta nel Profilo)"
        return "Prima chiudi KS Fit, poi avvia il nastro in modalità manuale: \(speed)."
    }

    private var customFooter: String {
        if !settingsStore.canCreateCustomWorkout {
            return "Hai raggiunto il massimo di \(AppSettings.maxCustomWorkouts) allenamenti: eliminane uno per crearne un altro."
        }
        if settingsStore.settings.customWorkouts.isEmpty {
            return "Ripetute, progressivi, corsa e cammino a tempo: scegli tu le fasi e il Watch ti guida una fase alla volta."
        }
        return "Tocca un allenamento per avviarlo, modificarlo o eliminarlo."
    }

    private func dialogMessage(for choice: WorkoutChoice, profile: HeartRateProfile) -> String {
        switch choice {
        case .preset(let goal):
            return "Obiettivo: \(goal.targetDescription(for: profile))"
        case .custom(let workout):
            guard let first = workout.plannedSteps(for: profile).first else { return workout.summary }
            return "\(workout.summary). Si parte con: \(first.label.lowercased()), \(first.length.shortText), \(first.targetText)."
        }
    }

    private func row(for choice: WorkoutChoice, detail: String?, profile: HeartRateProfile) -> some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    if let detail {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text(choice.targetDescription(for: profile))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: choice.symbolName)
                    .foregroundStyle(.red)
            }
            Spacer()
            if starting == choice {
                ProgressView()
            } else {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
    }

    private func start(_ choice: WorkoutChoice) async {
        starting = choice
        defer { starting = nil }
        settingsStore.sendStartRequest(for: choice)
        do {
            try await health.startWatchWorkout(for: choice.activity, onTreadmill: onTreadmill)
            started = choice
        } catch {
            started = nil
            errorMessage = "Non riesco ad aprire RitmoCoach sul Watch (\(error.localizedDescription)). Controlla che il Watch sia al polso, sbloccato e vicino all'iPhone, poi riprova."
        }
    }

    private var confirmationBinding: Binding<Bool> {
        Binding(
            get: { selected != nil },
            set: { if !$0 { selected = nil } }
        )
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }
}
