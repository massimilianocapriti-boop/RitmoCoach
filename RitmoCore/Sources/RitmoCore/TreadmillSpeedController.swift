import Foundation

/// Preferenze del tapis roulant, scelte sull'iPhone.
public struct TreadmillPreferences: Codable, Equatable, Sendable {
    /// Il Watch cambia da solo la velocità del nastro in base al battito.
    public var autoSpeed: Bool
    /// Il Watch non supera mai questa velocità (km/h).
    public var maxSpeed: Double
    /// Velocità a cui scendere se il battito supera il limite di sicurezza (km/h).
    public var safeSpeed: Double

    public static let maxSpeedRange = 3.0...12.0
    public static let safeSpeedRange = 2.0...5.0

    public init(autoSpeed: Bool = false, maxSpeed: Double = 8, safeSpeed: Double = 3.5) {
        self.autoSpeed = autoSpeed
        self.maxSpeed = maxSpeed
        self.safeSpeed = safeSpeed
    }

    private enum CodingKeys: String, CodingKey {
        case autoSpeed
        case maxSpeed
        case safeSpeed
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = TreadmillPreferences()
        autoSpeed = try container.decodeIfPresent(Bool.self, forKey: .autoSpeed) ?? defaults.autoSpeed
        maxSpeed = try container.decodeIfPresent(Double.self, forKey: .maxSpeed) ?? defaults.maxSpeed
        safeSpeed = try container.decodeIfPresent(Double.self, forKey: .safeSpeed) ?? defaults.safeSpeed
    }
}

/// Perché il Watch cambia la velocità.
public enum SpeedChangeReason: String, Equatable, Sendable {
    case faster
    case slower
    /// Battito oltre il limite di sicurezza.
    case safety
    /// Inizio di una fase di un allenamento personalizzato.
    case newStep
}

/// Una velocità da mandare al tapis roulant.
public struct SpeedChange: Equatable, Sendable {
    /// km/h, arrotondata a 0,1.
    public let speed: Double
    public let reason: SpeedChangeReason

    public init(speed: Double, reason: SpeedChangeReason) {
        self.speed = speed
        self.reason = reason
    }

    /// Testo da leggere a voce, senza punto finale.
    public var announcement: String {
        let value = RitmoFormat.speedNumber(speed)
        switch reason {
        case .faster: return "Aumento la velocità a \(value)"
        case .slower: return "Abbasso la velocità a \(value)"
        case .safety: return "Battito troppo alto: abbasso la velocità a \(value)"
        case .newStep: return "Velocità \(value)"
        }
    }
}

/// Regola la velocità del tapis roulant per tenere il battito nell'obiettivo.
///
/// Regole di sicurezza:
/// - non avvia e non ferma mai il nastro: cambia solo la velocità mentre gira;
/// - non supera mai `maxSpeed`;
/// - in base al battito cambia sempre di 0,5 km/h (scelta dell'utente) e al massimo ogni
///   45 s, perché il cuore reagisce con 30–60 s di ritardo;
/// - al cambio di fase (camminata → corsa e ritorno) va invece subito alla velocità
///   nuova, con un solo comando;
/// - accelera solo quando il coach lo permette (fine riscaldamento, fasi di lavoro);
/// - se il battito supera il limite di sicurezza scende subito a `safeSpeed`, sempre;
/// - se l'utente cambia velocità con i tasti o il telecomando, si ferma per 1 minuto
///   (scelta dell'utente, 29/11/2026; prima erano 2);
/// - nelle fasi con la velocità scelta dall'utente resta tra la sua minima e la sua massima
///   (la sicurezza può scendere sotto la minima).
public struct TreadmillSpeedController: Sendable {
    public var preferences: TreadmillPreferences

    public var minimumSpeed = 2.0
    /// Ogni cambio, in su o in giù.
    public var speedStep = 0.5
    public var adjustInterval: TimeInterval = 45
    public var safetyRepeat: TimeInterval = 20
    public var manualPause: TimeInterval = 60
    /// Tempo che il nastro impiega a raggiungere la velocità chiesta, per i cambi piccoli.
    public var rampTime: TimeInterval = 15
    /// Per i salti grandi (es. da 4 a 8 km/h al cambio di fase) il nastro ci mette di più:
    /// secondi per ogni km/h di differenza.
    public var rampPerKmh: TimeInterval = 8
    public var tolerance = 0.15
    /// Allenamenti personalizzati, cambio di fase senza velocità ricordata: km/h per bpm
    /// di differenza tra gli obiettivi.
    public var speedPerBeat = 0.1
    public var maxStepIncrease = 4.0
    public var maxStepDecrease = 6.0

    public private(set) var manualPauseUntil: Date?
    /// Limiti della fase in corso, se l'utente ha scelto la velocità (`PlannedStep.speed`).
    public private(set) var stepRange: ClosedRange<Double>?
    /// Velocità di partenza della fase non ancora mandata, perché il nastro era fermo o non
    /// ancora collegato: si manda al primo battito con il nastro in movimento.
    public private(set) var pendingStepSpeed: Double?
    private var commandedSpeed: Double?
    private var commandedAt: Date?
    private var commandedRamp: TimeInterval = 15
    private var lastAdjustment: Date?
    private var lastSafety: Date?
    /// Velocità usata l'ultima volta in ogni tipo di fase.
    private var memory: [String: Double] = [:]

    public init(preferences: TreadmillPreferences) {
        self.preferences = preferences
    }

    private var maxSpeed: Double {
        min(max(preferences.maxSpeed, minimumSpeed), TreadmillPreferences.maxSpeedRange.upperBound)
    }

    public func isPausedByUser(at date: Date) -> Bool {
        manualPauseUntil.map { date < $0 } ?? false
    }

    /// Velocità letta dal tapis roulant. Se, passato il tempo di accelerazione, è diversa
    /// da quella chiesta, l'ha cambiata l'utente: il Watch si ferma per un po'.
    public mutating func observe(speed: Double, at date: Date) {
        guard let commandedSpeed, let commandedAt,
              date.timeIntervalSince(commandedAt) >= commandedRamp else { return }
        if abs(speed - commandedSpeed) > tolerance {
            manualPauseUntil = date.addingTimeInterval(manualPause)
            self.commandedSpeed = nil
            self.commandedAt = nil
        }
    }

    /// Decide se cambiare velocità dopo un nuovo battito.
    public mutating func adjust(for coach: CoachSnapshot, currentSpeed: Double, at date: Date) -> SpeedChange? {
        guard currentSpeed > 0 else { return nil }
        let bpm = coach.heartRate

        // La sicurezza prima di tutto, anche se l'utente ha appena toccato i tasti.
        if bpm >= coach.safetyLimit {
            let safe = min(max(preferences.safeSpeed, minimumSpeed), maxSpeed)
            guard currentSpeed > safe + 0.05 else { return nil }
            if let lastSafety, date.timeIntervalSince(lastSafety) < safetyRepeat { return nil }
            lastSafety = date
            return command(safe, .safety, from: currentSpeed, at: date)
        }

        // Velocità di partenza della fase, rimasta in sospeso perché il nastro era fermo.
        if let pending = pendingStepSpeed {
            pendingStepSpeed = nil
            if abs(pending - currentSpeed) >= 0.1 {
                return command(pending, .newStep, from: currentSpeed, at: date)
            }
        }

        guard coach.mode == .steady, !isPausedByUser(at: date) else { return nil }
        if let lastAdjustment, date.timeIntervalSince(lastAdjustment) < adjustInterval { return nil }

        // Con la velocità scelta per la fase si resta tra la sua minima e la sua massima.
        let lowest = stepRange?.lowerBound ?? minimumSpeed
        let highest = stepRange?.upperBound ?? maxSpeed
        let upper = coach.target.upperBound + coach.hysteresis
        let lower = coach.target.lowerBound - coach.hysteresis
        if bpm > upper {
            guard coach.slowDownAllowed, coach.trend > -coach.trendThreshold else { return nil }
            let next = max(currentSpeed - speedStep, lowest)
            guard next < currentSpeed - 0.05 else { return nil }
            return command(next, .slower, from: currentSpeed, at: date)
        }
        if bpm < lower {
            // Con la velocità scelta per la fase si torna alla massima scelta in ogni tipo di
            // fase (non è accelerare oltre il piano); altrimenti valgono le regole del coach.
            let mayRise = stepRange != nil ? coach.slowDownAllowed : coach.speedUpAllowed
            guard mayRise, coach.trend < coach.trendThreshold else { return nil }
            let next = min(currentSpeed + speedStep, highest)
            guard next > currentSpeed + 0.05 else { return nil }
            return command(next, .faster, from: currentSpeed, at: date)
        }
        return nil
    }

    /// Limiti di una fase con la velocità scelta, dentro la velocità massima del Profilo.
    func range(for speed: StepSpeed) -> ClosedRange<Double> {
        let chosen = speed.sanitized
        let upper = min(chosen.maximum, maxSpeed)
        return min(chosen.minimum, upper)...upper
    }

    /// Inizio di una fase: la velocità nuova si manda subito, tutta in un colpo (non a passi
    /// di 0,5 come le correzioni per il battito).
    /// - Con la velocità scelta dall'utente: parte dalla sua massima, anche dopo una pausa
    ///   per i tasti, perché è un cambio previsto. Se il nastro è fermo (`currentSpeed` 0)
    ///   la manda appena si muove (vedi `adjust`).
    /// - Altrimenti torna alla velocità usata l'ultima volta in una fase uguale, anche dopo
    ///   i tasti (l'ha scelta l'utente); la prima volta la stima dalla differenza tra gli
    ///   obiettivi, con un salto limitato. Accelera solo nelle fasi di lavoro.
    public mutating func beginStep(
        _ step: PlannedStep,
        after previous: PlannedStep?,
        currentSpeed: Double,
        at date: Date
    ) -> SpeedChange? {
        if let previous, currentSpeed > 0 {
            memory[Self.key(for: previous)] = currentSpeed
        }
        pendingStepSpeed = nil
        stepRange = step.speed.map { range(for: $0) }
        if let range = stepRange {
            manualPauseUntil = nil
            guard currentSpeed > 0 else {
                pendingStepSpeed = range.upperBound
                return nil
            }
            guard abs(range.upperBound - currentSpeed) >= 0.1 else { return nil }
            return command(range.upperBound, .newStep, from: currentSpeed, at: date)
        }
        guard currentSpeed > 0 else { return nil }

        var next: Double
        let remembered = memory[Self.key(for: step)]
        if let remembered {
            // Velocità vera di una fase uguale: si riprende tutta, senza limiti di salto.
            next = remembered
        } else if !isPausedByUser(at: date), let previous, !step.intensity.isFree, !previous.intensity.isFree {
            // Le fasi "Tempo" non hanno una fascia vera: niente stima dagli obiettivi.
            let difference = Self.middle(of: step.target) - Self.middle(of: previous.target)
            next = currentSpeed + difference * speedPerBeat
            next = min(next, currentSpeed + maxStepIncrease)
            next = max(next, currentSpeed - maxStepDecrease)
        } else {
            return nil
        }
        // Nel recupero non accelera mai. Conta il tipo di fase: una corsa "Tempo" torna alla
        // sua velocità anche se lì il coach non dice mai "accelera".
        if !step.kind.allowsSpeedUp { next = min(next, currentSpeed) }
        // Il minimo non deve far accelerare: se l'utente cammina sotto i 2 km/h, si resta lì.
        next = min(max(next, min(minimumSpeed, currentSpeed)), maxSpeed)
        guard abs(next - currentSpeed) >= 0.1 else { return nil }
        // È un cambio previsto: finisce anche la pausa per i tasti.
        if remembered != nil { manualPauseUntil = nil }
        return command(next, .newStep, from: currentSpeed, at: date)
    }

    private mutating func command(
        _ speed: Double,
        _ reason: SpeedChangeReason,
        from currentSpeed: Double,
        at date: Date
    ) -> SpeedChange {
        let rounded = (speed * 10).rounded() / 10
        commandedSpeed = rounded
        commandedAt = date
        // Un salto grande richiede più tempo: prima non è un cambio fatto con i tasti.
        commandedRamp = max(rampTime, abs(rounded - currentSpeed) * rampPerKmh)
        lastAdjustment = date
        return SpeedChange(speed: rounded, reason: reason)
    }

    static func key(for step: PlannedStep) -> String {
        "\(step.kind.rawValue)-\(step.activity.rawValue)-\(Int(step.target.lowerBound))-\(Int(step.target.upperBound))"
    }

    static func middle(of range: ClosedRange<Double>) -> Double {
        (range.lowerBound + range.upperBound) / 2
    }
}
