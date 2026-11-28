import Foundation

/// Cosa il coach chiede di fare.
public enum CoachAdvice: String, Codable, Sendable {
    case speedUp
    case slowDown
    case keep
    case switchToWalk
    case switchToRun
    case stop
}

/// Posizione del battito rispetto all'obiettivo.
public enum HeartRateStatus: String, Sendable {
    case below
    case inTarget
    case above
    case danger
}

/// Un'indicazione da comunicare all'utente (vibrazione e/o voce).
public struct CoachCue: Equatable, Sendable {
    public let advice: CoachAdvice
    public let heartRate: Int
    public let date: Date

    public init(advice: CoachAdvice, heartRate: Int, date: Date) {
        self.advice = advice
        self.heartRate = heartRate
        self.date = date
    }
}

public struct CoachConfiguration: Equatable, Sendable {
    public var activity: ActivityKind
    public var mode: CoachMode
    /// Intervallo obiettivo in bpm.
    public var target: ClosedRange<Double>
    /// Oltre questo valore il coach dice di fermarsi.
    public var safetyLimit: Double

    /// Durante il riscaldamento non chiede di accelerare (è normale essere sotto zona).
    public var warmUp: TimeInterval = 300
    /// Margine fuori dall'intervallo prima di dare un'indicazione (evita indicazioni a raffica).
    public var hysteresis: Double = 3
    /// Costante di tempo della media esponenziale sul battito.
    public var smoothingTime: TimeInterval = 8
    /// Tempo continuativo in zona prima di dire "sei in zona".
    public var keepConfirmation: TimeInterval = 10
    /// Attesa dopo un'indicazione prima di darne una diversa: il cuore reagisce con 30–60 s di ritardo.
    public var settleTime: TimeInterval = 45
    /// Ogni quanto ripetere la stessa indicazione se sei ancora fuori zona.
    public var reminderInterval: TimeInterval = 90
    /// Se il battito si sta già muovendo verso la zona (bpm/min), non serve dire nulla.
    public var trendThreshold: Double = 4
    /// Ogni quanto ripetere l'avviso di battito troppo alto.
    public var dangerRepeat: TimeInterval = 20
    /// Corsa e cammino: durate minime/massime delle fasi.
    public var minRunDuration: TimeInterval = 60
    public var minWalkDuration: TimeInterval = 45
    public var maxWalkDuration: TimeInterval = 180
    /// Allenamenti personalizzati: se `false` il coach non chiede di accelerare
    /// (riscaldamento, recupero, defaticamento).
    public var allowsSpeedUp = true
    /// Allenamenti personalizzati: dopo un cambio di fase aspetta prima di dire
    /// "accelera" o "rallenta", perché il cuore ha bisogno di tempo per adattarsi.
    public var stepSettle: TimeInterval = 45
    /// Fasi "Tempo" (`IntensityTarget.free`): conta solo il limite alto. Niente "sei in
    /// zona" né "accelera"; sotto il limite alto il battito è "in obiettivo".
    public var ceilingOnly = false

    public init(activity: ActivityKind, mode: CoachMode = .steady, target: ClosedRange<Double>, safetyLimit: Double) {
        self.activity = activity
        self.mode = mode
        self.target = target
        self.safetyLimit = safetyLimit
    }
}

/// Stato del coach in un istante: serve a regolare il tapis roulant con le stesse
/// regole delle indicazioni a voce.
public struct CoachSnapshot: Equatable, Sendable {
    /// Battito medio (media esponenziale).
    public let heartRate: Double
    /// bpm al minuto.
    public let trend: Double
    public let target: ClosedRange<Double>
    public let safetyLimit: Double
    public let hysteresis: Double
    public let trendThreshold: Double
    public let mode: CoachMode
    /// Finito il riscaldamento, in una fase che lo permette e passata l'attesa del cambio fase.
    public let speedUpAllowed: Bool
    /// Passata l'attesa del cambio fase.
    public let slowDownAllowed: Bool

    public init(
        heartRate: Double,
        trend: Double = 0,
        target: ClosedRange<Double>,
        safetyLimit: Double,
        hysteresis: Double = 3,
        trendThreshold: Double = 4,
        mode: CoachMode = .steady,
        speedUpAllowed: Bool = true,
        slowDownAllowed: Bool = true
    ) {
        self.heartRate = heartRate
        self.trend = trend
        self.target = target
        self.safetyLimit = safetyLimit
        self.hysteresis = hysteresis
        self.trendThreshold = trendThreshold
        self.mode = mode
        self.speedUpAllowed = speedUpAllowed
        self.slowDownAllowed = slowDownAllowed
    }
}

/// Decide se aumentare, diminuire o mantenere il ritmo in base alla frequenza cardiaca.
///
/// Riceve i campioni di battito man mano che arrivano dal Watch e restituisce
/// un `CoachCue` solo quando c'è qualcosa da dire.
public struct CoachEngine: Sendable {
    /// Negli allenamenti personalizzati obiettivo e attività cambiano a ogni fase.
    public private(set) var configuration: CoachConfiguration

    public private(set) var smoothedHeartRate: Double?
    public private(set) var status: HeartRateStatus?
    /// Attività che il coach si aspetta in questo momento (nel corsa/cammino cambia di fase).
    public private(set) var currentActivity: ActivityKind
    public private(set) var lastCue: CoachCue?
    public private(set) var timeInTarget: TimeInterval = 0
    public private(set) var timeTracked: TimeInterval = 0

    private struct Point: Sendable {
        let date: Date
        let bpm: Double
    }

    private var history: [Point] = []
    private var startDate: Date?
    private var lastSampleDate: Date?
    private var inTargetSince: Date?
    private var lastDirectionalCueDate: Date?
    private var lastDangerCueDate: Date?
    private var phaseStart: Date?
    private var warmUpDone = false
    /// Inizio della fase in corso di un allenamento personalizzato.
    private var stepStart: Date?

    public init(configuration: CoachConfiguration) {
        self.configuration = configuration
        // Nel corsa/cammino si parte camminando (riscaldamento).
        currentActivity = configuration.mode == .runWalk ? .walking : configuration.activity
    }

    /// Passa a una nuova fase di un allenamento personalizzato: cambia obiettivo e
    /// attività senza perdere la media del battito e le statistiche.
    public mutating func beginStep(_ step: PlannedStep, at date: Date) {
        configuration.mode = .steady
        configuration.target = step.target
        configuration.activity = step.activity
        configuration.allowsSpeedUp = step.allowsSpeedUp
        configuration.ceilingOnly = step.intensity.isFree
        currentActivity = step.activity
        stepStart = date
        inTargetSince = nil
        // "Sei in zona" si può dire di nuovo nella fase nuova.
        lastCue = nil
    }

    /// Fine dell'allenamento personalizzato: resta l'obiettivo dell'ultima fase,
    /// ma il coach non chiede più di accelerare.
    public mutating func finishPlan() {
        configuration.allowsSpeedUp = false
    }

    /// Stato attuale per il tapis roulant; `nil` finché non arriva il primo battito.
    public func snapshot(at date: Date) -> CoachSnapshot? {
        guard let bpm = smoothedHeartRate else { return nil }
        let settling = stepStart.map { date.timeIntervalSince($0) < configuration.stepSettle } ?? false
        let elapsed = startDate.map { date.timeIntervalSince($0) } ?? 0
        return CoachSnapshot(
            heartRate: bpm,
            trend: trend,
            target: configuration.target,
            safetyLimit: configuration.safetyLimit,
            hysteresis: configuration.hysteresis,
            trendThreshold: configuration.trendThreshold,
            mode: configuration.mode,
            speedUpAllowed: elapsed >= configuration.warmUp && configuration.allowsSpeedUp && !settling,
            slowDownAllowed: !settling
        )
    }

    /// Frazione del tempo passato dentro l'obiettivo (0–1).
    public var timeInTargetFraction: Double {
        timeTracked > 0 ? timeInTarget / timeTracked : 0
    }

    /// Tendenza del battito negli ultimi 30 secondi, in bpm al minuto.
    public var trend: Double {
        guard history.count >= 3,
              let first = history.first,
              let last = history.last,
              last.date.timeIntervalSince(first.date) >= 10 else { return 0 }

        let xs = history.map { $0.date.timeIntervalSince(first.date) }
        let ys = history.map(\.bpm)
        let count = Double(history.count)
        let meanX = xs.reduce(0, +) / count
        let meanY = ys.reduce(0, +) / count
        var numerator = 0.0
        var denominator = 0.0
        for (x, y) in zip(xs, ys) {
            numerator += (x - meanX) * (y - meanY)
            denominator += (x - meanX) * (x - meanX)
        }
        guard denominator > 0 else { return 0 }
        return numerator / denominator * 60
    }

    /// Elabora un nuovo campione di frequenza cardiaca.
    /// - Returns: un'indicazione da comunicare, oppure `nil` se non c'è niente da dire.
    @discardableResult
    public mutating func process(heartRate: Double, at date: Date) -> CoachCue? {
        guard (30...240).contains(heartRate) else { return nil }
        if let last = lastSampleDate, date <= last { return nil }

        let start = startDate ?? date
        startDate = start
        if phaseStart == nil { phaseStart = date }

        // Media esponenziale: filtra gli sbalzi del sensore.
        let smoothed: Double
        if let previous = smoothedHeartRate, let last = lastSampleDate {
            let elapsed = date.timeIntervalSince(last)
            let alpha = 1 - exp(-elapsed / configuration.smoothingTime)
            smoothed = previous + alpha * (heartRate - previous)
            // I buchi lunghi (pausa) non contano nelle statistiche.
            if elapsed < 30 {
                timeTracked += elapsed
                if status == .inTarget { timeInTarget += elapsed }
            }
        } else {
            smoothed = heartRate
        }
        smoothedHeartRate = smoothed
        lastSampleDate = date
        history.append(Point(date: date, bpm: smoothed))
        history.removeAll { date.timeIntervalSince($0.date) > 30 }

        let newStatus = classify(smoothed)
        status = newStatus
        if newStatus == .inTarget {
            if inTargetSince == nil { inTargetSince = date }
        } else {
            inTargetSince = nil
        }

        guard let advice = decide(smoothed, at: date, elapsed: date.timeIntervalSince(start)) else { return nil }
        let cue = CoachCue(advice: advice, heartRate: Int(smoothed.rounded()), date: date)
        lastCue = cue
        return cue
    }

    // MARK: - Decisioni

    private func classify(_ bpm: Double) -> HeartRateStatus {
        if bpm >= configuration.safetyLimit { return .danger }
        if bpm > configuration.target.upperBound { return .above }
        if configuration.ceilingOnly { return .inTarget }
        if bpm < configuration.target.lowerBound { return .below }
        return .inTarget
    }

    private mutating func decide(_ bpm: Double, at date: Date, elapsed: TimeInterval) -> CoachAdvice? {
        // La sicurezza viene prima di tutto.
        if bpm >= configuration.safetyLimit {
            if let last = lastDangerCueDate, date.timeIntervalSince(last) < configuration.dangerRepeat {
                return nil
            }
            lastDangerCueDate = date
            lastDirectionalCueDate = date
            if configuration.mode == .runWalk, currentActivity == .running {
                switchPhase(to: .walking, at: date)
            }
            return .stop
        }

        switch configuration.mode {
        case .steady: return steadyAdvice(bpm, at: date, elapsed: elapsed)
        case .runWalk: return runWalkAdvice(bpm, at: date, elapsed: elapsed)
        }
    }

    private mutating func steadyAdvice(_ bpm: Double, at date: Date, elapsed: TimeInterval) -> CoachAdvice? {
        let target = configuration.target
        let margin = configuration.hysteresis
        let trend = self.trend
        // Subito dopo un cambio di fase il battito è ancora quello della fase prima.
        let settling = stepStart.map { date.timeIntervalSince($0) < configuration.stepSettle } ?? false

        let desired: CoachAdvice?
        if bpm > target.upperBound + margin {
            // Se sta già scendendo in fretta, l'utente ha già rallentato: aspetta.
            desired = settling || trend <= -configuration.trendThreshold ? nil : .slowDown
        } else if bpm < target.lowerBound - margin {
            if elapsed < configuration.warmUp || settling || !configuration.allowsSpeedUp {
                desired = nil
            } else {
                desired = trend >= configuration.trendThreshold ? nil : .speedUp
            }
        } else if configuration.ceilingOnly {
            desired = nil // fase "Tempo": niente "sei in zona"
        } else if target.contains(bpm) {
            desired = .keep
        } else {
            desired = nil // nella fascia di tolleranza: nessun cambiamento
        }

        guard let desired else { return nil }
        let previous = lastCue?.advice

        if desired == .keep {
            // "Sei in zona" una sola volta, dopo qualche secondo stabile.
            guard previous != .keep,
                  let since = inTargetSince,
                  date.timeIntervalSince(since) >= configuration.keepConfirmation else { return nil }
            return .keep
        }

        if let last = lastDirectionalCueDate {
            let wait = desired == previous ? configuration.reminderInterval : configuration.settleTime
            if date.timeIntervalSince(last) < wait { return nil }
        }
        lastDirectionalCueDate = date
        return desired
    }

    private mutating func runWalkAdvice(_ bpm: Double, at date: Date, elapsed: TimeInterval) -> CoachAdvice? {
        let target = configuration.target
        let timeInPhase = date.timeIntervalSince(phaseStart ?? date)

        switch currentActivity {
        case .running:
            guard bpm >= target.upperBound, timeInPhase >= configuration.minRunDuration else { return nil }
            switchPhase(to: .walking, at: date)
            return .switchToWalk

        case .walking:
            if !warmUpDone {
                guard elapsed >= configuration.warmUp, bpm < target.upperBound else { return nil }
                warmUpDone = true
            } else {
                let recovered = bpm <= target.lowerBound && timeInPhase >= configuration.minWalkDuration
                let walkedLongEnough = timeInPhase >= configuration.maxWalkDuration
                    && bpm < target.upperBound - configuration.hysteresis
                guard recovered || walkedLongEnough else { return nil }
            }
            switchPhase(to: .running, at: date)
            return .switchToRun
        }
    }

    private mutating func switchPhase(to activity: ActivityKind, at date: Date) {
        currentActivity = activity
        phaseStart = date
    }
}

// MARK: - Testi

extension CoachAdvice {
    public func message(for activity: ActivityKind) -> String {
        switch self {
        case .speedUp: return activity == .running ? "Aumenta il ritmo" : "Cammina più veloce"
        case .slowDown: return activity == .running ? "Rallenta" : "Rallenta il passo"
        case .keep: return "Sei in zona, mantieni il ritmo"
        case .switchToWalk: return "Passa alla camminata"
        case .switchToRun: return "Riprendi a correre"
        case .stop: return "Battito troppo alto, fermati e cammina"
        }
    }

    /// Nome del simbolo SF Symbols da mostrare.
    public var symbolName: String {
        switch self {
        case .speedUp: return "arrow.up.circle.fill"
        case .slowDown: return "arrow.down.circle.fill"
        case .keep: return "checkmark.circle.fill"
        case .switchToWalk: return "figure.walk"
        case .switchToRun: return "figure.run"
        case .stop: return "exclamationmark.triangle.fill"
        }
    }
}

extension CoachCue {
    public func spokenText(for activity: ActivityKind, includeHeartRate: Bool) -> String {
        let message = advice.message(for: activity)
        return includeHeartRate ? "\(message). Battito \(heartRate)." : "\(message)."
    }
}
