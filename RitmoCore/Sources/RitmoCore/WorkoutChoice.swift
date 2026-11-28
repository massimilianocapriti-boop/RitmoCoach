import Foundation

/// L'allenamento da eseguire sul Watch: uno di quelli pronti oppure uno creato dall'utente.
public enum WorkoutChoice: Codable, Equatable, Hashable, Sendable {
    case preset(WorkoutGoal)
    case custom(CustomWorkout)

    public var title: String {
        switch self {
        case .preset(let goal): return goal.title
        case .custom(let workout): return workout.displayName
        }
    }

    public var symbolName: String {
        switch self {
        case .preset(let goal): return goal.symbolName
        case .custom: return CustomWorkout.symbolName
        }
    }

    public var activity: ActivityKind {
        switch self {
        case .preset(let goal): return goal.activity
        case .custom(let workout): return workout.activity
        }
    }

    public var customWorkout: CustomWorkout? {
        if case .custom(let workout) = self { return workout }
        return nil
    }

    /// Configurazione iniziale del coach. Per un allenamento personalizzato è quella
    /// della prima fase: le successive arrivano con `CoachEngine.beginStep`.
    public func configuration(
        for profile: HeartRateProfile,
        preferences: CoachPreferences = CoachPreferences()
    ) -> CoachConfiguration {
        switch self {
        case .preset(let goal):
            return goal.configuration(for: profile, preferences: preferences)
        case .custom(let workout):
            guard let first = workout.plannedSteps(for: profile).first else {
                return WorkoutGoal.defaultGoal(for: workout.activity).configuration(for: profile, preferences: preferences)
            }
            var configuration = CoachConfiguration(
                activity: first.activity,
                mode: .steady,
                target: first.target,
                safetyLimit: profile.safetyLimit
            )
            // Il riscaldamento è una fase dell'allenamento, non serve quello delle preferenze.
            configuration.warmUp = 0
            configuration.allowsSpeedUp = first.allowsSpeedUp
            return configuration
        }
    }

    /// Le fasi da seguire; `nil` per gli allenamenti pronti.
    public func plan(for profile: HeartRateProfile, startTime: TimeInterval = 0, startDistance: Double = 0) -> WorkoutPlan? {
        guard case .custom(let workout) = self else { return nil }
        let steps = workout.plannedSteps(for: profile)
        return steps.isEmpty ? nil : WorkoutPlan(steps: steps, startTime: startTime, startDistance: startDistance)
    }

    /// Testo breve sotto il nome: l'obiettivo per quelli pronti, le fasi per quelli personalizzati.
    public func targetDescription(for profile: HeartRateProfile) -> String {
        switch self {
        case .preset(let goal): return goal.targetDescription(for: profile)
        case .custom(let workout): return workout.summary
        }
    }
}
