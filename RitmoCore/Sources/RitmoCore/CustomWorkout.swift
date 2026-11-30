import Foundation

// Allenamenti personalizzati: l'utente li crea sull'iPhone, il Watch li esegue fase per fase.
//
// Un allenamento è fatto di blocchi; ogni blocco è una lista di fasi che si può ripetere.
// Esempio: [10 min riscaldamento] + 6 × [3 min lavoro, 2 min recupero] + [5 min defaticamento].

/// Che cosa rappresenta una fase. Solo nelle fasi di lavoro il coach chiede di
/// accelerare: nelle altre stare sotto l'obiettivo va bene.
public enum StepKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case warmUp
    case work
    case recovery
    case coolDown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .warmUp: return "Riscaldamento"
        case .work: return "Lavoro"
        case .recovery: return "Recupero"
        case .coolDown: return "Defaticamento"
        }
    }

    /// Spiegazione per l'utente di come si comporta il coach in questa fase.
    public var explanation: String {
        switch self {
        case .warmUp:
            return "Si parte piano: il coach non ti chiede di accelerare e ti avvisa solo se vai troppo forte."
        case .work:
            return "La parte impegnativa: il coach ti dice di accelerare o rallentare per restare nell'obiettivo."
        case .recovery:
            return "Serve a far scendere il battito: il coach non ti chiede di accelerare."
        case .coolDown:
            return "Per finire con calma: il coach non ti chiede di accelerare."
        }
    }

    public var allowsSpeedUp: Bool { self == .work }
}

/// Quanto dura una fase: un tempo oppure una distanza.
public enum StepLength: Codable, Equatable, Hashable, Sendable {
    case time(seconds: Int)
    case distance(meters: Int)

    /// Durata minima di una fase a tempo (secondi).
    public static let minimumSeconds = 15
    /// Distanza minima di una fase a distanza (metri).
    public static let minimumMeters = 100

    /// Distanze proposte nell'editor.
    public static let distanceChoices = [
        100, 200, 300, 400, 500, 600, 800, 1000, 1200, 1500, 1600,
        2000, 2500, 3000, 4000, 5000, 6000, 8000, 10000,
    ]

    public var isDistance: Bool {
        if case .distance = self { return true }
        return false
    }

    /// Stessa misura, con i valori riportati nei limiti ammessi.
    public var sanitized: StepLength {
        switch self {
        case .time(let seconds): return .time(seconds: max(seconds, Self.minimumSeconds))
        case .distance(let meters): return .distance(meters: max(meters, Self.minimumMeters))
        }
    }

    /// Testo breve, es. "3 min", "1 min 30 s", "400 m", "1,5 km".
    public var shortText: String {
        switch self {
        case .time(let seconds):
            let minutes = seconds / 60
            let rest = seconds % 60
            if minutes > 0 && rest > 0 { return "\(minutes) min \(rest) s" }
            if minutes > 0 { return "\(minutes) min" }
            return "\(rest) s"
        case .distance(let meters):
            return meters < 1000 ? "\(meters) m" : "\(Self.kilometers(meters)) km"
        }
    }

    /// Testo da leggere a voce, es. "3 minuti", "1 minuto e 30 secondi", "1 chilometro".
    public var spokenText: String {
        switch self {
        case .time(let seconds):
            let minutes = seconds / 60
            let rest = seconds % 60
            var parts: [String] = []
            if minutes > 0 { parts.append(minutes == 1 ? "1 minuto" : "\(minutes) minuti") }
            if rest > 0 { parts.append(rest == 1 ? "1 secondo" : "\(rest) secondi") }
            return parts.isEmpty ? "0 secondi" : parts.joined(separator: " e ")
        case .distance(let meters):
            if meters < 1000 { return "\(meters) metri" }
            if meters == 1000 { return "1 chilometro" }
            return "\(Self.kilometers(meters)) chilometri"
        }
    }

    /// Chilometri con la virgola e senza zeri inutili: 1000 → "1", 1500 → "1,5", 2250 → "2,25".
    static func kilometers(_ meters: Int) -> String {
        let whole = meters / 1000
        let rest = meters % 1000
        guard rest > 0 else { return "\(whole)" }
        var decimals = String(rest)
        decimals = String(repeating: "0", count: max(3 - decimals.count, 0)) + decimals
        while decimals.hasSuffix("0") { decimals.removeLast() }
        return "\(whole),\(decimals)"
    }
}

/// Obiettivo cardiaco di una fase: una zona del profilo, battiti scelti a mano, oppure
/// nessuna fascia ("Tempo": conta solo la durata, es. corsa 3 minuti e cammino 1 minuto).
public enum IntensityTarget: Codable, Equatable, Hashable, Sendable {
    case zone(Int)
    case heartRate(lower: Int, upper: Int)
    /// Nessuna fascia: il coach interviene solo vicino al limite di sicurezza
    /// (vedi `freeCeilingMargin`).
    case free

    public static let heartRateLimits = 60...220

    /// Zona tra 1 e 5, battiti in ordine e dentro limiti ragionevoli.
    public var sanitized: IntensityTarget {
        switch self {
        case .zone(let number):
            return .zone(min(max(number, 1), 5))
        case .heartRate(let lower, let upper):
            let limits = Self.heartRateLimits
            let low = min(max(min(lower, upper), limits.lowerBound), limits.upperBound)
            let high = min(max(max(lower, upper), limits.lowerBound), limits.upperBound)
            return .heartRate(lower: low, upper: high)
        case .free:
            return .free
        }
    }

    public var isFree: Bool {
        if case .free = self { return true }
        return false
    }

    /// Obiettivo "Tempo": sopra (limite di sicurezza − 5) il coach dice di rallentare e il
    /// tapis roulant scende di 0,5 km/h; sotto (limite − 18) torna alla velocità scelta.
    /// Con la tolleranza di 3 bpm, l'intervallo interno è (limite − 15)…(limite − 8).
    public static let freeCeilingMargin = 5.0

    /// Battito oltre il quale una fase "Tempo" rallenta.
    public static func freeCeiling(for profile: HeartRateProfile) -> Double {
        profile.safetyLimit - freeCeilingMargin
    }

    /// Intervallo "ideale", prima dei limiti di sicurezza.
    func idealRange(for profile: HeartRateProfile) -> ClosedRange<Double> {
        switch sanitized {
        case .zone(let number):
            return profile.heartRateRange(forZone: number)
        case .heartRate(let lower, let upper):
            return Double(lower)...Double(upper)
        case .free:
            let ceiling = Self.freeCeiling(for: profile)
            return (ceiling - 10)...(ceiling - 3)
        }
    }

    /// "Z4 · 156–166 bpm" oppure "150–160 bpm", con l'intervallo già calcolato.
    func displayText(for range: ClosedRange<Double>) -> String {
        let bpm = "\(Int(range.lowerBound))–\(Int(range.upperBound)) bpm"
        switch sanitized {
        case .zone(let number): return "Z\(number) · \(bpm)"
        case .heartRate: return bpm
        case .free: return "Senza fascia"
        }
    }
}

extension ActivityKind {
    public var title: String {
        self == .running ? "Corsa" : "Cammino"
    }
}

/// Velocità del tapis roulant scelta per una fase (con la velocità automatica attiva).
///
/// La fase parte dalla massima. Se il battito supera l'obiettivo il Watch scende, mai sotto
/// la minima; nelle fasi di lavoro, se il battito torna sotto, risale fino alla massima.
/// Con minima e massima uguali la velocità resta fissa (salvo il limite di sicurezza).
public struct StepSpeed: Codable, Equatable, Hashable, Sendable {
    /// km/h.
    public var minimum: Double
    /// km/h: anche la velocità di partenza della fase.
    public var maximum: Double

    public init(minimum: Double, maximum: Double) {
        self.minimum = minimum
        self.maximum = maximum
    }

    /// Velocità che si possono scegliere per una fase, in km/h.
    public static let limits: ClosedRange<Double> = 1...12

    /// Arrotondata a 0,1 km/h, dentro i limiti, con la minima non sopra la massima.
    public var sanitized: StepSpeed {
        let upper = Self.rounded(min(max(maximum, Self.limits.lowerBound), Self.limits.upperBound))
        let lower = Self.rounded(min(max(minimum, Self.limits.lowerBound), upper))
        return StepSpeed(minimum: lower, maximum: upper)
    }

    public var isFixed: Bool {
        let speed = sanitized
        return speed.minimum == speed.maximum
    }

    /// "6,5–8 km/h", oppure "8 km/h" se è fissa.
    public var text: String {
        let speed = sanitized
        return isFixed
            ? RitmoFormat.speed(speed.maximum)
            : "\(RitmoFormat.speedNumber(speed.minimum))–\(RitmoFormat.speed(speed.maximum))"
    }

    /// Proposta quando l'utente la attiva: 6,5–8 per la corsa, 4–5 per il cammino,
    /// senza superare la velocità massima del Profilo.
    public static func suggested(for activity: ActivityKind, maxSpeed: Double) -> StepSpeed {
        let maximum = min(activity == .running ? 8 : 5, maxSpeed)
        let minimum = maximum - (activity == .running ? 1.5 : 1)
        return StepSpeed(minimum: minimum, maximum: maximum).sanitized
    }

    static func rounded(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }
}

/// Una fase: cosa fai (corri o cammini), per quanto e a che battito.
public struct WorkoutStep: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var kind: StepKind
    public var activity: ActivityKind
    public var length: StepLength
    public var target: IntensityTarget
    /// Velocità del tapis roulant; `nil` = la sceglie il Watch. Manca negli allenamenti
    /// salvati dalle versioni precedenti: la decodifica la lascia `nil`.
    public var speed: StepSpeed?

    public init(
        id: UUID = UUID(),
        kind: StepKind,
        activity: ActivityKind,
        length: StepLength,
        target: IntensityTarget,
        speed: StepSpeed? = nil
    ) {
        self.id = id
        self.kind = kind
        self.activity = activity
        self.length = length
        self.target = target
        self.speed = speed
    }

    /// Fase nuova nell'editor: copia l'ultima, oppure 5 minuti di corsa in zona 2.
    public static func newStep(after previous: WorkoutStep?) -> WorkoutStep {
        guard let previous else {
            return WorkoutStep(kind: .work, activity: .running, length: .time(seconds: 300), target: .zone(2))
        }
        return WorkoutStep(
            kind: previous.kind,
            activity: previous.activity,
            length: previous.length,
            target: previous.target,
            speed: previous.speed
        )
    }

    /// Obiettivo in battiti per il profilo, con le stesse regole di sicurezza degli
    /// allenamenti pronti (vedi `HeartRateProfile.safeTarget`).
    public func resolvedTarget(for profile: HeartRateProfile) -> ClosedRange<Double> {
        profile.safeTarget(target.idealRange(for: profile))
    }

    /// `true` se l'obiettivo è stato abbassato per restare sotto il limite di sicurezza.
    public func isLimitedBySafety(for profile: HeartRateProfile) -> Bool {
        resolvedTarget(for: profile).upperBound < target.idealRange(for: profile).upperBound
    }

    /// "Z4 · 156–166 bpm" per il profilo.
    public func targetText(for profile: HeartRateProfile) -> String {
        target.displayText(for: resolvedTarget(for: profile))
    }
}

/// Un gruppo di fasi che si ripete, es. 6 × (3 min lavoro + 2 min recupero).
public struct WorkoutBlock: Codable, Equatable, Hashable, Identifiable, Sendable {
    public static let repeatRange = 1...30

    public var id: UUID
    public var repeats: Int
    public var steps: [WorkoutStep]

    public init(id: UUID = UUID(), repeats: Int = 1, steps: [WorkoutStep]) {
        self.id = id
        self.repeats = repeats
        self.steps = steps
    }

    var effectiveRepeats: Int {
        min(max(repeats, Self.repeatRange.lowerBound), Self.repeatRange.upperBound)
    }
}

/// Allenamento creato dall'utente.
public struct CustomWorkout: Codable, Equatable, Hashable, Identifiable, Sendable {
    public static let defaultName = "Allenamento personalizzato"
    public static let symbolName = "list.bullet.clipboard"

    public var id: UUID
    public var name: String
    public var blocks: [WorkoutBlock]

    public init(id: UUID = UUID(), name: String, blocks: [WorkoutBlock]) {
        self.id = id
        self.name = name
        self.blocks = blocks
    }

    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.defaultName : trimmed
    }

    /// Si può salvare solo se c'è almeno una fase.
    public var hasSteps: Bool {
        blocks.contains { !$0.steps.isEmpty }
    }

    /// Le fasi nell'ordine in cui si eseguono, con le ripetizioni già espanse.
    public var sequence: [WorkoutStep] {
        blocks.flatMap { block in
            (0..<block.effectiveRepeats).flatMap { _ in block.steps }
        }
    }

    /// Corsa se almeno una fase è di corsa, altrimenti camminata. Decide il tipo
    /// di allenamento salvato in Salute.
    public var activity: ActivityKind {
        sequence.contains { $0.activity == .running } ? .running : .walking
    }

    public var stepCount: Int { sequence.count }

    /// Somma delle fasi a tempo (secondi).
    public var totalDuration: TimeInterval {
        sequence.reduce(TimeInterval(0)) { total, step in
            if case .time(let seconds) = step.length.sanitized { return total + TimeInterval(seconds) }
            return total
        }
    }

    /// Somma delle fasi a distanza (metri).
    public var totalDistance: Double {
        sequence.reduce(0.0) { total, step in
            if case .distance(let meters) = step.length.sanitized { return total + Double(meters) }
            return total
        }
    }

    /// Riassunto, es. "8 fasi · 21 min · 3 km".
    public var summary: String {
        var parts = [stepCount == 1 ? "1 fase" : "\(stepCount) fasi"]
        if totalDuration > 0 { parts.append(StepLength.time(seconds: Int(totalDuration)).shortText) }
        if totalDistance > 0 { parts.append(StepLength.distance(meters: Int(totalDistance)).shortText) }
        return parts.joined(separator: " · ")
    }

    /// Le fasi pronte per il Watch: obiettivo in battiti ed etichetta ("Ripetuta 2 di 6").
    /// Le fasi dei blocchi ripetuti sanno a che giro appartengono (`repeatPosition`):
    /// serve a chiedere, alla fine, se fare un'altra ripetuta.
    public func plannedSteps(for profile: HeartRateProfile) -> [PlannedStep] {
        var result: [PlannedStep] = []
        for (blockIndex, block) in blocks.enumerated() where !block.steps.isEmpty {
            let repeats = block.effectiveRepeats
            for round in 1...repeats {
                for (index, step) in block.steps.enumerated() {
                    let position = repeats > 1
                        ? RepeatPosition(block: blockIndex, round: round, index: index, stepsPerRound: block.steps.count)
                        : nil
                    result.append(PlannedStep(
                        number: result.count + 1,
                        label: PlannedStep.label(for: step.kind, round: round, of: repeats),
                        kind: step.kind,
                        activity: step.activity,
                        length: step.length.sanitized,
                        target: step.resolvedTarget(for: profile),
                        intensity: step.target.sanitized,
                        speed: step.speed?.sanitized,
                        repeatPosition: position
                    ))
                }
            }
        }
        return result
    }
}

/// Modelli da cui partire per creare un allenamento.
public enum WorkoutTemplate: String, CaseIterable, Identifiable, Sendable {
    case intervals
    case distanceRepeats
    case progressive
    case runWalk
    case walkIntervals
    case blank

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .intervals: return "Ripetute a tempo"
        case .distanceRepeats: return "Ripetute sui 1000 m"
        case .progressive: return "Progressivo"
        case .runWalk: return "Corsa e cammino a tempo"
        case .walkIntervals: return "Camminata a intervalli"
        case .blank: return "Allenamento libero"
        }
    }

    public var detail: String {
        switch self {
        case .intervals:
            return "10 min di riscaldamento, 6 × (3 min in zona 4 + 2 min di recupero), 5 min di defaticamento"
        case .distanceRepeats:
            return "10 min di riscaldamento, 5 × (1000 m in zona 4 + 2 min di recupero), 5 min di defaticamento"
        case .progressive:
            return "10 min in zona 2, 10 min in zona 3, 5 min in zona 4, 5 min di defaticamento"
        case .runWalk:
            return "5 min di cammino, 8 × (2 min di corsa + 1 min di cammino), 5 min di cammino"
        case .walkIntervals:
            return "5 min tranquilli, 6 × (3 min a passo svelto + 2 min tranquilli), 5 min tranquilli"
        case .blank:
            return "Una sola fase di 30 minuti in zona 2: aggiungi tu le altre"
        }
    }

    /// Crea un allenamento nuovo (con identificativi nuovi) a partire dal modello.
    public func make() -> CustomWorkout {
        typealias S = WorkoutStep
        func timed(_ kind: StepKind, _ activity: ActivityKind, minutes: Int, zone: Int) -> S {
            S(kind: kind, activity: activity, length: .time(seconds: minutes * 60), target: .zone(zone))
        }
        func distance(_ kind: StepKind, _ activity: ActivityKind, meters: Int, zone: Int) -> S {
            S(kind: kind, activity: activity, length: .distance(meters: meters), target: .zone(zone))
        }

        let blocks: [WorkoutBlock]
        switch self {
        case .intervals:
            blocks = [
                WorkoutBlock(steps: [timed(.warmUp, .running, minutes: 10, zone: 2)]),
                WorkoutBlock(repeats: 6, steps: [
                    timed(.work, .running, minutes: 3, zone: 4),
                    timed(.recovery, .running, minutes: 2, zone: 1),
                ]),
                WorkoutBlock(steps: [timed(.coolDown, .running, minutes: 5, zone: 1)]),
            ]
        case .distanceRepeats:
            blocks = [
                WorkoutBlock(steps: [timed(.warmUp, .running, minutes: 10, zone: 2)]),
                WorkoutBlock(repeats: 5, steps: [
                    distance(.work, .running, meters: 1000, zone: 4),
                    timed(.recovery, .running, minutes: 2, zone: 1),
                ]),
                WorkoutBlock(steps: [timed(.coolDown, .running, minutes: 5, zone: 1)]),
            ]
        case .progressive:
            blocks = [
                WorkoutBlock(steps: [
                    timed(.warmUp, .running, minutes: 10, zone: 2),
                    timed(.work, .running, minutes: 10, zone: 3),
                    timed(.work, .running, minutes: 5, zone: 4),
                    timed(.coolDown, .running, minutes: 5, zone: 1),
                ]),
            ]
        case .runWalk:
            blocks = [
                WorkoutBlock(steps: [timed(.warmUp, .walking, minutes: 5, zone: 1)]),
                WorkoutBlock(repeats: 8, steps: [
                    timed(.work, .running, minutes: 2, zone: 2),
                    timed(.recovery, .walking, minutes: 1, zone: 1),
                ]),
                WorkoutBlock(steps: [timed(.coolDown, .walking, minutes: 5, zone: 1)]),
            ]
        case .walkIntervals:
            blocks = [
                WorkoutBlock(steps: [timed(.warmUp, .walking, minutes: 5, zone: 1)]),
                WorkoutBlock(repeats: 6, steps: [
                    timed(.work, .walking, minutes: 3, zone: 2),
                    timed(.recovery, .walking, minutes: 2, zone: 1),
                ]),
                WorkoutBlock(steps: [timed(.coolDown, .walking, minutes: 5, zone: 1)]),
            ]
        case .blank:
            blocks = [WorkoutBlock(steps: [timed(.work, .running, minutes: 30, zone: 2)])]
        }
        return CustomWorkout(name: title, blocks: blocks)
    }
}
