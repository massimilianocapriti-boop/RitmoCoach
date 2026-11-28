import Foundation

public enum ActivityKind: String, Codable, Sendable {
    case running
    case walking
}

public enum CoachMode: String, Codable, Sendable {
    /// Mantieni la frequenza cardiaca dentro l'intervallo obiettivo.
    case steady
    /// Corri finché la FC sale al limite alto, poi cammina finché scende al limite basso.
    case runWalk
}

/// Gli allenamenti che si possono avviare dal Watch.
public enum WorkoutGoal: String, Codable, CaseIterable, Identifiable, Sendable {
    case easyWalk
    case briskWalk
    case runWalk
    case easyRun
    case steadyRun
    case tempoRun

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .easyWalk: return "Camminata"
        case .briskWalk: return "Camminata veloce"
        case .runWalk: return "Corsa e cammino"
        case .easyRun: return "Corsa lenta"
        case .steadyRun: return "Corsa media"
        case .tempoRun: return "Corsa a soglia"
        }
    }

    public var detail: String {
        switch self {
        case .easyWalk: return "Passo tranquillo, zona 1–2"
        case .briskWalk: return "Passo svelto, zona 2"
        case .runWalk: return "Alterna corsa e cammino guidato dal battito"
        case .easyRun: return "Fondo lento, zona 2"
        case .steadyRun: return "Fondo medio, zona 3"
        case .tempoRun: return "Ritmo impegnativo, zona 4"
        }
    }

    public var symbolName: String {
        switch self {
        case .easyWalk: return "figure.walk"
        case .briskWalk: return "figure.walk.motion"
        case .runWalk: return "figure.mixed.cardio"
        case .easyRun, .steadyRun: return "figure.run"
        case .tempoRun: return "bolt.heart.fill"
        }
    }

    public var activity: ActivityKind {
        switch self {
        case .easyWalk, .briskWalk: return .walking
        case .runWalk, .easyRun, .steadyRun, .tempoRun: return .running
        }
    }

    public var mode: CoachMode {
        self == .runWalk ? .runWalk : .steady
    }

    /// Allenamento da usare quando si conosce solo l'attività: per esempio se il
    /// Watch viene avviato dall'iPhone prima che arrivi la scelta precisa.
    public static func defaultGoal(for activity: ActivityKind) -> WorkoutGoal {
        activity == .running ? .easyRun : .briskWalk
    }

    /// Intervallo obiettivo come frazione della riserva cardiaca.
    /// Per "corsa e cammino": limite basso = riparti a correre, limite alto = passa al cammino.
    public var reserveRange: ClosedRange<Double> {
        switch self {
        case .easyWalk: return 0.45...0.60
        case .briskWalk: return 0.55...0.68
        case .runWalk: return 0.60...0.75
        case .easyRun: return 0.60...0.70
        case .steadyRun: return 0.70...0.80
        case .tempoRun: return 0.80...0.88
        }
    }

    public func configuration(
        for profile: HeartRateProfile,
        preferences: CoachPreferences = CoachPreferences()
    ) -> CoachConfiguration {
        let safety = profile.safetyLimit
        let ideal = profile.heartRateRange(forReserve: reserveRange)
        // L'obiettivo non deve mai avvicinarsi al limite di sicurezza.
        let upper = min(ideal.upperBound, safety - 5)
        let lower = min(ideal.lowerBound, upper - 6)
        var configuration = CoachConfiguration(
            activity: activity,
            mode: mode,
            target: lower...upper,
            safetyLimit: safety
        )
        configuration.warmUp = TimeInterval(max(preferences.warmUpMinutes, 0) * 60)
        return configuration
    }

    /// Testo breve dell'obiettivo, es. "132–144 bpm".
    public func targetDescription(for profile: HeartRateProfile) -> String {
        let target = configuration(for: profile).target
        let lower = Int(target.lowerBound)
        let upper = Int(target.upperBound)
        switch mode {
        case .steady: return "\(lower)–\(upper) bpm"
        case .runWalk: return "corri fino a \(upper), cammina fino a \(lower) bpm"
        }
    }
}
