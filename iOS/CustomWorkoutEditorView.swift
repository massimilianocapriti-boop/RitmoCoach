import SwiftUI
import RitmoCore

/// Primo passo per creare un allenamento: si parte da un modello e poi si modifica.
struct TemplatePickerView: View {
    let onFinish: () -> Void

    var body: some View {
        List {
            Section {
                ForEach(WorkoutTemplate.allCases) { template in
                    NavigationLink {
                        CustomWorkoutEditorView(workout: template.make(), isNew: true, onFinish: onFinish)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(template.title)
                                .font(.headline)
                            Text(template.detail)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            } header: {
                Text("Parti da un modello")
            } footer: {
                Text("Nel passo successivo puoi cambiare nome, fasi, durate, obiettivi e ripetizioni.")
            }
        }
        .navigationTitle("Nuovo allenamento")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Annulla", action: onFinish)
            }
        }
    }
}

/// Modifica di un allenamento personalizzato: nome, blocchi ripetuti e fasi.
///
/// Lavora su una copia (`draft`) e salva solo con "Salva". Le modifiche a blocchi e
/// fasi passano per l'identificativo, non per la posizione, così eliminare una riga
/// mentre un'altra è aperta non può far chiudere l'app.
struct CustomWorkoutEditorView: View {
    @Environment(SettingsStore.self) private var settingsStore

    @State private var draft: CustomWorkout
    @State private var confirmingDelete = false
    private let isNew: Bool
    private let onFinish: () -> Void

    init(workout: CustomWorkout, isNew: Bool, onFinish: @escaping () -> Void) {
        _draft = State(initialValue: workout)
        self.isNew = isNew
        self.onFinish = onFinish
    }

    var body: some View {
        let profile = settingsStore.settings.profile

        Form {
            Section {
                TextField("Nome dell'allenamento", text: $draft.name)
                LabeledContent("Totale", value: draft.summary)
            } footer: {
                Text("A ogni cambio di fase il Watch vibra e ti dice cosa fare. Il coach ti chiede di accelerare solo nelle fasi di lavoro; nel riscaldamento, nel recupero e nel defaticamento ti avvisa solo se vai troppo forte.")
            }

            ForEach(Array(draft.blocks.enumerated()), id: \.element.id) { index, block in
                Section {
                    Stepper(value: repeatsBinding(block.id), in: WorkoutBlock.repeatRange) {
                        LabeledContent("Ripeti", value: block.repeats == 1 ? "1 volta" : "\(block.repeats) volte")
                    }
                    ForEach(block.steps) { step in
                        NavigationLink {
                            StepEditorView(
                                step: stepBinding(block: block.id, step: step.id),
                                profile: profile,
                                treadmill: settingsStore.settings.treadmill
                            ) {
                                deleteStep(step.id, from: block.id)
                            }
                        } label: {
                            StepRow(step: step, profile: profile, showsSpeed: settingsStore.settings.treadmill.autoSpeed)
                        }
                    }
                    .onDelete { offsets in
                        updateBlock(block.id) { $0.steps.remove(atOffsets: offsets) }
                    }
                    Button {
                        updateBlock(block.id) { block in
                            let next = WorkoutStep.newStep(after: block.steps.last)
                            block.steps.append(next)
                        }
                    } label: {
                        Label("Aggiungi fase", systemImage: "plus")
                    }
                    if draft.blocks.count > 1 {
                        Button(role: .destructive) {
                            removeBlock(block.id)
                        } label: {
                            Label("Elimina blocco", systemImage: "trash")
                        }
                    }
                } header: {
                    Text("Blocco \(index + 1)")
                } footer: {
                    if block.repeats > 1 && !block.steps.isEmpty {
                        if block.steps.contains(where: { $0.kind == .work }) {
                            Text("Le fasi di questo blocco si ripetono \(block.repeats) volte di seguito. All'ultimo giro il Watch ti chiede se ne vuoi un'altra: rispondi con Sì o No sul Watch, oppure con il doppio tap per dire sì.")
                        } else {
                            Text("Le fasi di questo blocco si ripetono \(block.repeats) volte di seguito.")
                        }
                    }
                }
            }

            Section {
                Button {
                    addBlock()
                } label: {
                    Label("Aggiungi blocco", systemImage: "plus.rectangle.on.rectangle")
                }
            } footer: {
                Text("Un blocco è un gruppo di fasi che si può ripetere, per esempio 6 × (3 minuti veloce + 2 minuti piano).")
            }

            if !isNew {
                Section {
                    Button("Elimina allenamento", role: .destructive) {
                        confirmingDelete = true
                    }
                }
            }
        }
        .navigationTitle(isNew ? "Nuovo allenamento" : "Modifica")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isNew {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla", action: onFinish)
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Salva", action: save)
                    .disabled(!draft.hasSteps)
            }
        }
        .confirmationDialog("Eliminare \(draft.displayName)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Elimina", role: .destructive) {
                settingsStore.deleteCustomWorkout(id: draft.id)
                onFinish()
            }
            Button("Annulla", role: .cancel) {}
        }
    }

    // MARK: - Modifiche

    private func save() {
        var workout = draft
        workout.name = workout.name.trimmingCharacters(in: .whitespacesAndNewlines)
        workout.blocks.removeAll { $0.steps.isEmpty }
        settingsStore.saveCustomWorkout(workout)
        onFinish()
    }

    private func updateBlock(_ id: UUID, _ change: (inout WorkoutBlock) -> Void) {
        var blocks = draft.blocks
        guard let index = blocks.firstIndex(where: { $0.id == id }) else { return }
        change(&blocks[index])
        draft.blocks = blocks
    }

    private func addBlock() {
        let lastStep = draft.blocks.last?.steps.last
        draft.blocks.append(WorkoutBlock(steps: [.newStep(after: lastStep)]))
    }

    private func removeBlock(_ id: UUID) {
        draft.blocks.removeAll { $0.id == id }
    }

    private func deleteStep(_ stepID: UUID, from blockID: UUID) {
        updateBlock(blockID) { block in
            block.steps.removeAll { $0.id == stepID }
        }
    }

    private func repeatsBinding(_ id: UUID) -> Binding<Int> {
        Binding(
            get: { draft.blocks.first(where: { $0.id == id })?.repeats ?? 1 },
            set: { value in updateBlock(id) { $0.repeats = value } }
        )
    }

    private func stepBinding(block blockID: UUID, step stepID: UUID) -> Binding<WorkoutStep> {
        Binding(
            get: {
                let block = draft.blocks.first(where: { $0.id == blockID })
                let fallback = WorkoutStep(id: stepID, kind: .work, activity: .running, length: .time(seconds: 300), target: .zone(2))
                return block?.steps.first(where: { $0.id == stepID }) ?? fallback
            },
            set: { value in
                updateBlock(blockID) { block in
                    guard let index = block.steps.firstIndex(where: { $0.id == stepID }) else { return }
                    block.steps[index] = value
                }
            }
        )
    }
}

/// Una riga dell'editor: "Lavoro · 3 min" e sotto "Corsa · Z4 · 156–166 bpm".
struct StepRow: View {
    let step: WorkoutStep
    let profile: HeartRateProfile
    /// Mostra la velocità del tapis roulant scelta per la fase.
    var showsSpeed = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: step.activity == .running ? "figure.run" : "figure.walk")
                .font(.title3)
                .foregroundStyle(color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(step.kind.title) · \(step.length.shortText)")
                    .font(.headline)
                Text("\(step.activity.title) · \(step.targetText(for: profile))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                if showsSpeed, let speed = step.speed {
                    Label("Tapis roulant \(speed.text)", systemImage: "speedometer")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var color: Color {
        switch step.kind {
        case .warmUp: return .orange
        case .work: return .red
        case .recovery: return .blue
        case .coolDown: return .teal
        }
    }
}
