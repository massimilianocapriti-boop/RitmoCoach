import SwiftUI
import RitmoCore

/// Modifica di una fase: tipo, corsa o cammino, durata (tempo o distanza), obiettivo e,
/// con la velocità automatica attiva, la velocità del tapis roulant.
struct StepEditorView: View {
    @Binding var step: WorkoutStep
    let profile: HeartRateProfile
    let treadmill: TreadmillPreferences
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("ritmocoach.onTreadmill") private var onTreadmill = false

    init(
        step: Binding<WorkoutStep>,
        profile: HeartRateProfile,
        treadmill: TreadmillPreferences,
        onDelete: @escaping () -> Void
    ) {
        _step = step
        self.profile = profile
        self.treadmill = treadmill
        self.onDelete = onDelete
    }

    private enum LengthMode: Hashable {
        case time
        case distance
    }

    private enum TargetMode: Hashable {
        case zone
        case heartRate
        case free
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
                     ? "All'aperto la distanza la misura il GPS del Watch, sul tapis roulant il nastro."
                     : "Il tempo si ferma quando metti in pausa l'allenamento sul Watch.")
            }

            Section {
                Picker("Obiettivo", selection: targetMode) {
                    Text("Zona").tag(TargetMode.zone)
                    Text("Battiti").tag(TargetMode.heartRate)
                    Text("Tempo").tag(TargetMode.free)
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
                case .free:
                    LabeledContent("Rallenta sopra", value: "\(freeCeiling) bpm")
                }

                if !step.target.isFree {
                    LabeledContent("Per il tuo profilo", value: step.targetText(for: profile))
                }
            } header: {
                Text("Obiettivo cardiaco")
            } footer: {
                if step.target.isFree {
                    Text("Nessuna fascia cardiaca: conta solo la durata della fase, per esempio corsa 3 minuti e cammino 1 minuto. Il Watch interviene solo vicino al tuo limite di sicurezza (\(Int(profile.safetyLimit)) bpm): sopra \(freeCeiling) bpm ti dice di rallentare e, sul tapis roulant, abbassa di 0,5 km/h alla volta; quando il battito scende sotto \(freeCeiling - 13) bpm torna alla velocità che hai scelto.")
                } else if step.isLimitedBySafety(for: profile) {
                    Text("Abbassato per restare almeno 5 bpm sotto il tuo limite di sicurezza (\(Int(profile.safetyLimit)) bpm).")
                } else {
                    Text("Le zone si calcolano dal tuo profilo: se cambi età o FC a riposo, l'obiettivo si aggiorna da solo.")
                }
            }

            treadmillSection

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

    // MARK: - Tapis roulant

    @ViewBuilder
    private var treadmillSection: some View {
        if treadmill.autoSpeed {
            Section {
                Toggle("Scegli la velocità", isOn: hasSpeed)
                if let speed = step.speed {
                    Stepper(value: maximumSpeed, in: StepSpeed.limits.lowerBound...speedCeiling, step: 0.1) {
                        LabeledContent("Massima (partenza)", value: RitmoFormat.speed(speed.maximum))
                    }
                    Stepper(value: minimumSpeed, in: StepSpeed.limits.lowerBound...speedCeiling, step: 0.1) {
                        LabeledContent("Minima", value: RitmoFormat.speed(speed.minimum))
                    }
                }
            } header: {
                Text("Tapis roulant")
            } footer: {
                Text(speedFooter)
            }
        } else if onTreadmill {
            Section {
                Text("Per scegliere la velocità del tapis roulant in ogni fase, attiva Velocità automatica in Profilo → Tapis roulant.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Tapis roulant")
            }
        }
    }

    /// Le velocità della fase non vanno oltre la velocità massima del Profilo.
    private var speedCeiling: Double {
        min(max(treadmill.maxSpeed, StepSpeed.limits.lowerBound + 0.5), StepSpeed.limits.upperBound)
    }

    private var speedFooter: String {
        guard let speed = step.speed else {
            return "Se non la scegli, il Watch regola la velocità da solo in base al battito."
        }
        var text = "La fase parte subito dalla velocità massima, in un colpo solo. Se il battito supera l'obiettivo, il Watch abbassa la velocità di 0,5 km/h alla volta, al massimo ogni 45 secondi, mai sotto la minima"
        text += step.target.isFree
            ? " (con l'obiettivo Tempo, solo vicino al limite di sicurezza); quando il battito torna giù, la rialza fino alla massima."
            : "; quando il battito torna sotto l'obiettivo, la rialza fino alla massima."
        if speed.isFixed {
            text += " Con minima e massima uguali la velocità resta fissa."
        }
        text += " Se il battito supera il limite di sicurezza scende comunque a \(RitmoFormat.speed(treadmill.safeSpeed))."
        if speed.maximum > treadmill.maxSpeed {
            text += " Non supera mai la velocità massima del Profilo (\(RitmoFormat.speed(treadmill.maxSpeed)))."
        }
        return text
    }

    private var hasSpeed: Binding<Bool> {
        Binding(
            get: { step.speed != nil },
            set: { isOn in
                step.speed = isOn ? StepSpeed.suggested(for: step.activity, maxSpeed: treadmill.maxSpeed) : nil
            }
        )
    }

    /// Alzando la minima sopra la massima si alza anche la massima, e viceversa.
    private var maximumSpeed: Binding<Double> {
        Binding(
            get: { step.speed?.maximum ?? StepSpeed.limits.lowerBound },
            set: { value in
                guard var speed = step.speed else { return }
                speed.maximum = value
                speed.minimum = min(speed.minimum, value)
                step.speed = speed.sanitized
            }
        )
    }

    private var minimumSpeed: Binding<Double> {
        Binding(
            get: { step.speed?.minimum ?? StepSpeed.limits.lowerBound },
            set: { value in
                guard var speed = step.speed else { return }
                speed.minimum = value
                speed.maximum = max(speed.maximum, value)
                step.speed = speed.sanitized
            }
        )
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

    /// Battito oltre il quale una fase "Tempo" rallenta.
    private var freeCeiling: Int {
        Int(IntensityTarget.freeCeiling(for: profile))
    }

    private var targetMode: Binding<TargetMode> {
        Binding(
            get: {
                switch step.target {
                case .zone: return .zone
                case .heartRate: return .heartRate
                case .free: return .free
                }
            },
            set: { mode in
                switch (mode, step.target) {
                case (.free, _):
                    step.target = .free
                case (.zone, .free):
                    step.target = .zone(2)
                case (.heartRate, .free):
                    let range = profile.safeTarget(profile.heartRateRange(forZone: 2))
                    step.target = .heartRate(lower: Int(range.lowerBound), upper: Int(range.upperBound))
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
