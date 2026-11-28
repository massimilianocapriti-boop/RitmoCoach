import SwiftUI
import RitmoCore

struct SummaryView: View {
    @Environment(WorkoutManager.self) private var workoutManager
    let summary: WorkoutSummaryData

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(summary.title)
                    .font(.headline)
                SummaryRow(title: "Durata", value: RitmoFormat.duration(summary.duration), color: .yellow)
                if let stepsText = summary.stepsText {
                    SummaryRow(title: "Fasi completate", value: stepsText, color: .cyan)
                }
                SummaryRow(title: "Distanza", value: RitmoFormat.distance(meters: summary.distance), color: .green)
                SummaryRow(title: "FC media", value: "\(Int(summary.averageHeartRate.rounded())) bpm", color: .red)
                SummaryRow(
                    title: "Tempo in zona",
                    value: summary.timeInTargetFraction.formatted(.percent.precision(.fractionLength(0))),
                    color: .mint
                )
                SummaryRow(title: "Energia attiva", value: "\(Int(summary.activeEnergy.rounded())) kcal", color: .pink)

                Button("Fine") {
                    workoutManager.dismissSummary()
                }
                .padding(.top, 8)
            }
            .scenePadding()
        }
        .navigationTitle("Riepilogo")
    }
}

private struct SummaryRow: View {
    let title: String
    let value: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.title3, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
        }
    }
}
