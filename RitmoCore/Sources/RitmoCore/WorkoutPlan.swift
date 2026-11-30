import Foundation

/// Una fase di un allenamento personalizzato, già calcolata sul profilo:
/// obiettivo in battiti, etichetta ("Ripetuta 2 di 6") e testo da leggere a voce.
public struct PlannedStep: Equatable, Sendable {
    /// Posizione nell'allenamento, da 1.
    public internal(set) var number: Int
    public internal(set) var label: String
    public let kind: StepKind
    public let activity: ActivityKind
    public let length: StepLength
    /// Obiettivo in bpm, già sotto il limite di sicurezza.
    public let target: ClosedRange<Double>
    /// Come l'ha scelto l'utente: zona o battiti.
    public let intensity: IntensityTarget
    /// Velocità del tapis roulant scelta dall'utente, se c'è.
    public let speed: StepSpeed?
    /// Blocco e giro, solo per le fasi dei blocchi ripetuti più di una volta.
    public internal(set) var repeatPosition: RepeatPosition?

    public init(
        number: Int,
        label: String,
        kind: StepKind,
        activity: ActivityKind,
        length: StepLength,
        target: ClosedRange<Double>,
        intensity: IntensityTarget,
        speed: StepSpeed? = nil,
        repeatPosition: RepeatPosition? = nil
    ) {
        self.number = number
        self.label = label
        self.kind = kind
        self.activity = activity
        self.length = length
        self.target = target
        self.intensity = intensity
        self.speed = speed
        self.repeatPosition = repeatPosition
    }

    /// "Ripetuta 2 di 6" per il lavoro dei blocchi ripetuti, altrimenti il nome del tipo.
    static func label(for kind: StepKind, round: Int, of rounds: Int) -> String {
        rounds > 1 && kind == .work ? "Ripetuta \(round) di \(rounds)" : kind.title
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

/// Dove sta una fase dentro un blocco ripetuto, es. il recupero del giro 3 di 6.
public struct RepeatPosition: Equatable, Sendable {
    /// Blocco dell'allenamento, da 0.
    public let block: Int
    /// Giro, da 1.
    public let round: Int
    /// Posizione della fase nel giro, da 0.
    public let index: Int
    public let stepsPerRound: Int

    public init(block: Int, round: Int, index: Int, stepsPerRound: Int) {
        self.block = block
        self.round = round
        self.index = index
        self.stepsPerRound = stepsPerRound
    }

    public var isLastOfRound: Bool { index == stepsPerRound - 1 }
}

/// Alla fine delle ripetute il Watch chiede se farne un'altra. Si risponde sul Watch
/// (pulsanti o doppio tap): Apple non permette alle app del Watch di riconoscere la voce.
public struct RepeatQuestion: Equatable, Sendable {
    /// Fase durante la quale vale la domanda: finita quella, si prosegue.
    public let stepNumber: Int
    /// Ripetute del blocco, compresa quella appena fatta (o in corso).
    public let rounds: Int
    /// `true` se la domanda arriva durante l'ultima ripetuta: succede quando nel blocco
    /// non c'è un recupero dopo il lavoro.
    public let duringWork: Bool

    public init(stepNumber: Int, rounds: Int, duringWork: Bool) {
        self.stepNumber = stepNumber
        self.rounds = rounds
        self.duringWork = duringWork
    }

    /// Titolo sul Watch.
    public var title: String {
        duringWork ? "È l'ultima ripetuta" : "\(rounds) ripetute fatte"
    }

    /// Letto a voce dopo l'annuncio della fase.
    public var spokenText: String {
        duringWork
            ? "È l'ultima ripetuta: alla fine ne vuoi un'altra? Rispondi sul Watch."
            : "Ripetute finite: ne vuoi fare un'altra? Rispondi sul Watch."
    }

    public static let acceptedText = "Va bene: un'altra ripetuta alla fine di questa fase."
    public static let declinedText = "Va bene, niente altre ripetute."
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

    /// Le fasi; crescono se l'utente chiede altre ripetute (`addRound`).
    public private(set) var steps: [PlannedStep]
    /// Indice della fase in corso; vale `steps.count` quando l'allenamento è finito.
    public private(set) var currentIndex = 0
    private var stepStartTime: TimeInterval
    private var stepStartDistance: Double
    /// Fase in cui l'utente ha già risposto alla domanda sulle ripetute.
    private var answeredStepNumber: Int?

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

    // MARK: - Altre ripetute

    /// Domanda "ne vuoi un'altra?", valida per tutta l'ultima fase dell'ultimo giro di un
    /// blocco ripetuto con del lavoro (di solito l'ultimo recupero). `nil` se non c'è niente
    /// da chiedere, se l'utente ha già risposto o se il blocco è arrivato a 30 giri.
    public var repeatQuestion: RepeatQuestion? {
        guard let step = currentStep,
              let position = step.repeatPosition,
              position.isLastOfRound,
              position.round < WorkoutBlock.repeatRange.upperBound,
              answeredStepNumber != step.number,
              nextStep?.repeatPosition?.block != position.block,
              steps.contains(where: { $0.repeatPosition?.block == position.block && $0.kind == .work })
        else { return nil }
        return RepeatQuestion(stepNumber: step.number, rounds: position.round, duringWork: step.kind == .work)
    }

    /// Risposta "sì": aggiunge un giro del blocco subito dopo la fase in corso, che resta
    /// com'è. Le ripetute del blocco diventano "di N + 1"; alla fine del giro nuovo si
    /// richiede. Restituisce `false` se non c'era una domanda.
    @discardableResult
    public mutating func addRound() -> Bool {
        guard repeatQuestion != nil, let current = currentStep, let position = current.repeatPosition else {
            return false
        }
        let rounds = position.round + 1
        let added: [PlannedStep] = steps
            .filter { $0.repeatPosition?.block == position.block && $0.repeatPosition?.round == position.round }
            .map { step -> PlannedStep in
                var copy = step
                if let old = step.repeatPosition {
                    copy.repeatPosition = RepeatPosition(block: old.block, round: rounds, index: old.index, stepsPerRound: old.stepsPerRound)
                }
                return copy
            }
        steps.insert(contentsOf: added, at: currentIndex + 1)
        for index in steps.indices {
            steps[index].number = index + 1
            if let other = steps[index].repeatPosition, other.block == position.block {
                steps[index].label = PlannedStep.label(for: steps[index].kind, round: other.round, of: rounds)
            }
        }
        answeredStepNumber = current.number
        return true
    }

    /// Risposta "no": il piano prosegue com'era e la domanda non si ripete.
    /// Senza risposta succede lo stesso quando finisce la fase.
    public mutating func declineMoreRounds() {
        if let question = repeatQuestion {
            answeredStepNumber = question.stepNumber
        }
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
