import Foundation

/// Una fase di un allenamento personalizzato, già calcolata sul profilo:
/// obiettivo in battiti, etichetta ("Ripetuta 2 di 6") e testo da leggere a voce.
public struct PlannedStep: Equatable, Sendable {
    /// Posizione nell'allenamento, da 1.
    public let number: Int
    public let label: String
    public let kind: StepKind
    public let activity: ActivityKind
    public let length: StepLength
    /// Obiettivo in bpm, già sotto il limite di sicurezza.
    public let target: ClosedRange<Double>
    /// Come l'ha scelto l'utente: zona o battiti.
    public let intensity: IntensityTarget
    /// Velocità del tapis roulant scelta dall'utente, se c'è.
    public let speed: StepSpeed?

    public init(
        number: Int,
        label: String,
        kind: StepKind,
        activity: ActivityKind,
        length: StepLength,
        target: ClosedRange<Double>,
        intensity: IntensityTarget,
        speed: StepSpeed? = nil
    ) {
        self.number = number
        self.label = label
        self.kind = kind
        self.activity = activity
        self.length = length
        self.target = target
        self.intensity = intensity
        self.speed = speed
    }

    /// Il coach chiede di accelerare solo nel lavoro, e mai nelle fasi "Tempo".
    public var allowsSpeedUp: Bool { kind.allowsSpeedUp && !intensity.isFree }

    /// "Z4 · 156–166 bpm" oppure "150–160 bpm".
    public var targetText: String {
        intensity.displayText(for: target)
    }

    /// Letto a voce all'inizio della fase, es. "Ripetuta 2 di 6: corri 3 minuti, zona 4."
    public var announcement: String {
        let verb = activity == .running ? "corri" : "cammina"
        guard let spokenTarget else { return "\(label): \(verb) \(length.spokenText)." }
        return "\(label): \(verb) \(length.spokenText), \(spokenTarget)."
    }

    private var spokenTarget: String? {
        switch intensity.sanitized {
        case .zone(let number):
            return "zona \(number)"
        case .heartRate:
            return "tra \(Int(target.lowerBound)) e \(Int(target.upperBound)) battiti"
        case .free:
            return nil
        }
    }
}

/// Cosa è successo all'avanzare del piano.
public enum PlanEvent: Equatable, Sendable {
    /// È iniziata una fase nuova.
    case stepStarted(PlannedStep)
    /// Tutte le fasi sono finite.
    case completed
}

/// Quanto manca alla fine della fase in corso.
public enum StepRemaining: Equatable, Sendable {
    case time(TimeInterval)
    case distance(Double)

    /// "01:23" oppure "350 m".
    public var text: String {
        switch self {
        case .time(let seconds):
            // Arrotonda per eccesso: "00:01" fino all'ultimo secondo.
            return RitmoFormat.duration(seconds.rounded(.up))
        case .distance(let meters):
            let rounded = Int(meters.rounded(.up))
            return rounded < 1000 ? "\(rounded) m" : RitmoFormat.distance(meters: Double(rounded))
        }
    }
}

/// Avanzamento di un allenamento personalizzato sul Watch.
///
/// Si aggiorna con il tempo di allenamento (senza le pause) e la distanza percorsa.
/// Le fasi a tempo finiscono esattamente alla loro durata, anche se l'aggiornamento
/// arriva un attimo dopo: il ritardo non si accumula da una fase all'altra.
public struct WorkoutPlan: Equatable, Sendable {
    public static let completionMessage = "Allenamento completato. Puoi continuare piano oppure terminare dal Watch."

    public let steps: [PlannedStep]
    /// Indice della fase in corso; vale `steps.count` quando l'allenamento è finito.
    public private(set) var currentIndex = 0
    private var stepStartTime: TimeInterval
    private var stepStartDistance: Double

    public init(steps: [PlannedStep], startTime: TimeInterval = 0, startDistance: Double = 0) {
        self.steps = steps
        stepStartTime = startTime
        stepStartDistance = startDistance
    }

    public var isCompleted: Bool { currentIndex >= steps.count }
    public var completedSteps: Int { min(currentIndex, steps.count) }

    public var currentStep: PlannedStep? {
        isCompleted ? nil : steps[currentIndex]
    }

    public var nextStep: PlannedStep? {
        currentIndex + 1 < steps.count ? steps[currentIndex + 1] : nil
    }

    /// Fa avanzare il piano.
    /// - Parameters:
    ///   - activeTime: tempo di allenamento senza le pause, in secondi.
    ///   - distance: metri percorsi dall'inizio dell'allenamento.
    /// - Returns: la fase appena iniziata, `.completed` alla fine, `nil` se non cambia niente.
    public mutating func update(activeTime: TimeInterval, distance: Double) -> PlanEvent? {
        var changed = false
        while let step = currentStep {
            switch step.length {
            case .time(let seconds):
                let end = stepStartTime + TimeInterval(seconds)
                guard activeTime >= end else { return changed ? event : nil }
                stepStartTime = end
                stepStartDistance = distance
            case .distance(let meters):
                let end = stepStartDistance + Double(meters)
                guard distance >= end else { return changed ? event : nil }
                stepStartDistance = end
                stepStartTime = activeTime
            }
            currentIndex += 1
            changed = true
        }
        return changed ? event : nil
    }

    private var event: PlanEvent {
        currentStep.map(PlanEvent.stepStarted) ?? .completed
    }

    /// Quanto manca alla fine della fase in corso (`nil` se l'allenamento è finito).
    public func remaining(activeTime: TimeInterval, distance: Double) -> StepRemaining? {
        guard let step = currentStep else { return nil }
        switch step.length {
        case .time(let seconds):
            return .time(max(stepStartTime + TimeInterval(seconds) - activeTime, 0))
        case .distance(let meters):
            return .distance(max(stepStartDistance + Double(meters) - distance, 0))
        }
    }
}
