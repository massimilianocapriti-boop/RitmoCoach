import SwiftUI
import HealthKit
import RitmoCore

/// Allenamento in corso: scorri a sinistra per i comandi, a destra per i dati.
struct WorkoutView: View {
    @Environment(WorkoutManager.self) private var workoutManager
    @State private var selection = Page.metrics

    private enum Page {
        case controls
        case metrics
    }

    var body: some View {
        if workoutManager.sessionState == .ended {
            ProgressView("Salvataggio…")
        } else {
            TabView(selection: $selection) {
                ControlsView().tag(Page.controls)
                MetricsView().tag(Page.metrics)
            }
            .onChange(of: workoutManager.sessionState) { _, _ in
                // Dopo pausa/ripresa torna ai dati.
                withAnimation { selection = .metrics }
            }
        }
    }
}

private struct MetricsView: View {
    @Environment(WorkoutManager.self) private var workoutManager

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 4) {
                Text(RitmoFormat.duration(workoutManager.builder?.elapsedTime ?? 0))
                    .font(.system(.title3, design: .rounded).monospacedDigit())
                    .foregroundStyle(.yellow)

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(heartRateText)
                        .font(.system(size: 48, weight: .semibold, design: .rounded).monospacedDigit())
                    Image(systemName: "heart.fill")
                        .font(.title3)
                }
                .foregroundStyle(statusColor)

                Text(targetLine)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if let cue = workoutManager.lastCue, context.date.timeIntervalSince(cue.date) < 30 {
                    Label(cue.advice.message(for: activity), systemImage: cue.advice.symbolName)
                        .font(.footnote.weight(.semibold))
                        .padding(.vertical, 4)
                        .padding(.horizontal, 8)
                        .background(color(for: cue.advice).opacity(0.35), in: Capsule())
                }

                Text("\(RitmoFormat.pace(metersPerSecond: workoutManager.speed)) /km · \(RitmoFormat.distance(meters: workoutManager.distance))")
                    .font(.footnote.monospacedDigit())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding()
        }
    }

    private var activity: ActivityKind {
        workoutManager.coach?.currentActivity ?? .running
    }

    private var heartRateText: String {
        workoutManager.heartRate > 0 ? "\(Int(workoutManager.heartRate.rounded()))" : "--"
    }

    private var targetLine: String {
        guard let coach = workoutManager.coach else { return "" }
        let target = coach.configuration.target
        switch coach.configuration.mode {
        case .steady:
            return "Obiettivo \(Int(target.lowerBound))–\(Int(target.upperBound)) · Z\(workoutManager.currentZone)"
        case .runWalk:
            return coach.currentActivity == .running
                ? "Corri fino a \(Int(target.upperBound))"
                : "Cammina fino a \(Int(target.lowerBound))"
        }
    }

    private var statusColor: Color {
        switch workoutManager.coach?.status {
        case .below: return .blue
        case .inTarget: return .green
        case .above: return .orange
        case .danger: return .red
        case nil: return .white
        }
    }

    private func color(for advice: CoachAdvice) -> Color {
        switch advice {
        case .speedUp: return .blue
        case .slowDown: return .orange
        case .keep: return .green
        case .switchToWalk, .switchToRun: return .yellow
        case .stop: return .red
        }
    }
}

private struct ControlsView: View {
    @Environment(WorkoutManager.self) private var workoutManager

    var body: some View {
        let isRunning = workoutManager.sessionState == .running
        HStack(spacing: 16) {
            VStack {
                Button {
                    workoutManager.end()
                } label: {
                    Image(systemName: "xmark")
                }
                .tint(.red)
                .font(.title2)
                Text("Termina")
            }
            VStack {
                Button {
                    workoutManager.togglePause()
                } label: {
                    Image(systemName: isRunning ? "pause" : "play")
                }
                .tint(.yellow)
                .font(.title2)
                Text(isRunning ? "Pausa" : "Riprendi")
            }
        }
    }
}
