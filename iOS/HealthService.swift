import Foundation
import HealthKit
import Observation
import RitmoCore

enum WatchStartError: LocalizedError {
    case noResponse

    var errorDescription: String? {
        "il Watch non ha risposto"
    }
}

struct WorkoutRecord: Identifiable, Sendable {
    let id: UUID
    let start: Date
    let isRunning: Bool
    let duration: TimeInterval
    let distance: Double?
    let averageHeartRate: Double?
}

/// Lettura dei dati da Salute: profilo (età, FC a riposo) e allenamenti passati.
@MainActor
@Observable
final class HealthService {
    private(set) var workouts: [WorkoutRecord] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    @ObservationIgnored private let store = HKHealthStore()

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func requestAuthorization() async {
        guard isAvailable else {
            errorMessage = "Salute non è disponibile su questo dispositivo."
            return
        }
        var read: Set<HKObjectType> = [
            HKObjectType.workoutType(),
            HKQuantityType(.heartRate),
            HKQuantityType(.restingHeartRate),
            HKQuantityType(.distanceWalkingRunning),
        ]
        if let dateOfBirth = HKObjectType.characteristicType(forIdentifier: .dateOfBirth) {
            read.insert(dateOfBirth)
        }
        do {
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: read)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Età dalla data di nascita e FC a riposo più recente misurata dal Watch.
    func importProfileValues() async -> (age: Int?, restingHeartRate: Int?) {
        await requestAuthorization()

        var age: Int?
        if let components = try? store.dateOfBirthComponents(),
           let birthDate = Calendar.current.date(from: components) {
            age = Calendar.current.dateComponents([.year], from: birthDate, to: .now).year
        }

        var resting: Int?
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.restingHeartRate))],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1
        )
        if let sample = try? await descriptor.result(for: store).first {
            let bpm = sample.quantity.doubleValue(for: .count().unitDivided(by: .minute()))
            resting = Int(bpm.rounded())
        }
        return (age, resting)
    }

    /// Apre l'app sul Watch e le chiede di avviare un allenamento di questo tipo.
    /// L'allenamento preciso lo manda `SettingsStore.sendStartRequest(for:)`.
    /// "Al chiuso" dice al Watch di collegarsi al tapis roulant.
    func startWatchWorkout(for activity: ActivityKind, onTreadmill: Bool = false) async throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activity == .running ? .running : .walking
        configuration.locationType = onTreadmill ? .indoor : .outdoor
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            store.startWatchApp(with: configuration) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: WatchStartError.noResponse)
                }
            }
        }
    }

    func loadWorkouts(limit: Int = 30) async {
        guard isAvailable else { return }
        isLoading = true
        defer { isLoading = false }

        let predicate = NSCompoundPredicate(orPredicateWithSubpredicates: [
            HKQuery.predicateForWorkouts(with: .running),
            HKQuery.predicateForWorkouts(with: .walking),
        ])
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: limit
        )

        do {
            let results = try await descriptor.result(for: store)
            let bpmUnit = HKUnit.count().unitDivided(by: .minute())
            workouts = results.map { workout in
                WorkoutRecord(
                    id: workout.uuid,
                    start: workout.startDate,
                    isRunning: workout.workoutActivityType == .running,
                    duration: workout.duration,
                    distance: workout.statistics(for: HKQuantityType(.distanceWalkingRunning))?
                        .sumQuantity()?.doubleValue(for: .meter()),
                    averageHeartRate: workout.statistics(for: HKQuantityType(.heartRate))?
                        .averageQuantity()?.doubleValue(for: bpmUnit)
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
