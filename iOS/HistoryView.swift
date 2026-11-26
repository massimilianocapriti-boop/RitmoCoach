import SwiftUI
import RitmoCore

struct HistoryView: View {
    @Environment(HealthService.self) private var health

    var body: some View {
        NavigationStack {
            List {
                if health.workouts.isEmpty && !health.isLoading {
                    ContentUnavailableView(
                        "Nessun allenamento",
                        systemImage: "figure.run",
                        description: Text("Le corse e le camminate registrate con Apple Watch compariranno qui.")
                    )
                }
                ForEach(health.workouts) { workout in
                    WorkoutRow(workout: workout)
                }
            }
            .overlay {
                if health.isLoading && health.workouts.isEmpty {
                    ProgressView()
                }
            }
            .navigationTitle("Storico")
            .refreshable { await health.loadWorkouts() }
            .task { await health.loadWorkouts() }
        }
    }
}

private struct WorkoutRow: View {
    let workout: WorkoutRecord

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: workout.isRunning ? "figure.run" : "figure.walk")
                .font(.title2)
                .foregroundStyle(.green)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(workout.start, format: .dateTime.weekday(.wide).day().month().hour().minute())
                    .font(.headline)
                HStack(spacing: 10) {
                    Text(RitmoFormat.duration(workout.duration))
                    if let distance = workout.distance {
                        Text(RitmoFormat.distance(meters: distance))
                    }
                    if let heartRate = workout.averageHeartRate {
                        Label("\(Int(heartRate.rounded()))", systemImage: "heart.fill")
                    }
                }
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }
}
