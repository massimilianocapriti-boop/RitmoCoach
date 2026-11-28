import SwiftUI
import RitmoCore

/// Modifica di una fase: tipo, corsa o cammino, durata (tempo o distanza) e obiettivo.
struct StepEditorView: View {
    @Binding var step: WorkoutStep
    let profile: HeartRateProfile
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss

    init(step: Binding<WorkoutStep>, profile: HeartRateProfile, onDelete: @escaping () -> Void) {
        _step = step
        self.profile = profile
        self.onDelete = onDelete
    }

    private enum LengthMode: Hashable {
        case time
        case distance
    }

    private enum TargetMode: Hashable {
        case zone
        case heartRate
    }

    var body: some View {
        Form {
            Section {
                Picker("Tipo", selection: $step.kind) {
                    ForEach(StepKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                Picker("Attività", selection: $step.activity) {
                    Text("Corsa").tag(ActivityKind.running)
                    Text("Cammino").tag(ActivityKind.walking)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Fase")
            } footer: {
                Text(step.kind.explanation)
            }

            Section {
                Picker("Misura", selection: lengthMode) {
                    Text("Tempo").tag(LengthMode.time)
                    Text("Distanza").tag(LengthMode.distance)
                }
                .pickerStyle(.segmented)

                switch step.length {
                case .time(let seconds):
                    Stepper(value: minutes, in: 0...180) {
                        LabeledContent("Minuti", value: "\(seconds / 60)")
                    }
                    Stepper(value: extraSeconds, in: 0...45, step: 15) {
                        LabeledContent("Secondi", value: "\(seconds % 60)")
                    }
                case .distance(let meters):
                    Picker("Distanza", selection: distanceMeters) {
                        ForEach(distanceChoices(including: meters), id: \.self) { value in
                            Text(StepLength.distance(meters: value).shortText).tag(value)
                        }
                    }
                }
            } header: {
                Text("Durata")
            } footer: {
                Text(step.length.isDistance
                     ? "La distanza la misura il Watch con il GPS: all'aperto è più precisa."
                     : "Il tempo si ferma quando metti in pausa l'allenamento sul Watch.")
            }

            Section {
                Picker("Obiettivo", selection: targetMode) {
                    Text("Zona").tag(TargetMode.zone)
                    Text("Battiti").tag(TargetMode.heartRate)
                }
                .pickerStyle(.segmented)

                switch step.target {
                case .zone:
                    Picker("Zona", selection: zoneNumber) {
                        ForEach(profile.zones) { zone in
                            Text("Z\(zone.number) · \(zone.name)").tag(zone.number)
                        }
                    }
                case .heartRate(let lower, let upper):
                    Stepper(value: lowerHeartRate, in: 60...210) {
                        LabeledContent("Da", value: "\(lower) bpm")
                    }
                    Stepper(value: upperHeartRate, in: 65...220) {
                        LabeledContent("A", value: "\(upper) bpm")
                    }
                }

                LabeledContent("Per il tuo profilo", value: step.targetText(for: profile))
            } header: {
                Text("Obiettivo cardiaco")
            } footer: {
                if step.isLimitedBySafety(for: profile) {
                    Text("Abbassato per restare almeno 5 bpm sotto il tuo limite di sicurezza (\(Int(profile.safetyLimit)) bpm).")
                } else {
                    Text("Le zone si calcolano dal tuo profilo: se cambi età o FC a riposo, l'obiettivo si aggiorna da solo.")
                }
            }

            Section {
                Button("Elimina fase", role: .destructive) {
                    onDelete()
                    dismiss()
                }
            }
        }
        .navigationTitle(step.kind.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Durata

    private var lengthMode: Binding<LengthMode> {
        Binding(
            get: { step.length.isDistance ? .distance : .time },
            set: { mode in
                switch mode {
                case .time where step.length.isDistance:
                    step.length = .time(seconds: 300)
                case .distance where !step.length.isDistance:
                    step.length = .distance(meters: 1000)
                default:
                    break
                }
            }
        )
    }

    private var currentSeconds: Int {
        if case .time(let seconds) = step.length { return seconds }
        return 0
    }

    private var minutes: Binding<Int> {
        Binding(
            get: { currentSeconds / 60 },
            set: { setTime(minutes: $0, seconds: currentSeconds % 60) }
        )
    }

    private var extraSeconds: Binding<Int> {
        Binding(
            get: { currentSeconds % 60 },
            set: { setTime(minutes: currentSeconds / 60, seconds: $0) }
        )
    }

    private func setTime(minutes: Int, seconds: Int) {
        step.length = .time(seconds: max(minutes * 60 + seconds, StepLength.minimumSeconds))
    }

    private var distanceMeters: Binding<Int> {
        Binding(
            get: {
                if case .distance(let meters) = step.length { return meters }
                return 1000
            },
            set: { step.length = .distance(meters: $0) }
        )
    }

    private func distanceChoices(including meters: Int) -> [Int] {
        var choices = StepLength.distanceChoices
        if !choices.contains(meters) {
            choices.append(meters)
            choices.sort()
        }
        return choices
    }

    // MARK: - Obiettivo

    private var targetMode: Binding<TargetMode> {
        Binding(
            get: {
                if case .zone = step.target { return .zone }
                return .heartRate
            },
            set: { mode in
                switch (mode, step.target) {
                case (.heartRate, .zone):
                    // Parte dai battiti della zona scelta.
                    let range = step.resolvedTarget(for: profile)
                    step.target = .heartRate(lower: Int(range.lowerBound), upper: Int(range.upperBound))
                case (.zone, .heartRate(let lower, let upper)):
                    // Sceglie la zona che contiene il centro dell'intervallo.
                    let middle = Double(lower + upper) / 2
                    step.target = .zone(min(max(profile.zone(for: middle), 1), 5))
                default:
                    break
                }
            }
        )
    }

    private var zoneNumber: Binding<Int> {
        Binding(
            get: {
                if case .zone(let number) = step.target.sanitized { return number }
                return 2
            },
            set: { step.target = .zone($0) }
        )
    }

    private var heartRateBounds: (lower: Int, upper: Int) {
        if case .heartRate(let lower, let upper) = step.target { return (lower, upper) }
        let range = step.resolvedTarget(for: profile)
        return (Int(range.lowerBound), Int(range.upperBound))
    }

    /// Il limite basso resta almeno 5 bpm sotto quello alto.
    private var lowerHeartRate: Binding<Int> {
        Binding(
            get: { heartRateBounds.lower },
            set: { value in
                let upper = heartRateBounds.upper
                step.target = .heartRate(lower: min(value, upper - 5), upper: upper)
            }
        )
    }

    /// Il limite alto resta almeno 5 bpm sopra quello basso.
    private var upperHeartRate: Binding<Int> {
        Binding(
            get: { heartRateBounds.upper },
            set: { value in
                let lower = heartRateBounds.lower
                step.target = .heartRate(lower: lower, upper: max(value, lower + 5))
            }
        )
    }
}
