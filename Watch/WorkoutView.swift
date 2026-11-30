import SwiftUI
import HealthKit
import RitmoCore

/// Allenamento in corso: scorri a sinistra per i comandi, a destra per i dati e,
/// negli allenamenti personalizzati, ancora a destra per l'elenco delle fasi.
struct WorkoutView: View {
    @Environment(WorkoutManager.self) private var workoutManager
    @State private var selection = Page.metrics

    private enum Page {
        case controls
        case metrics
        case plan
        case treadmill
    }

    var body: some View {
        if workoutManager.sessionState == .ended {
            ProgressView("Salvataggio…")
        } else if let question = workoutManager.repeatQuestion {
            RepeatQuestionView(question: question)
        } else {
            TabView(selection: $selection) {
                ControlsView().tag(Page.controls)
                MetricsView().tag(Page.metrics)
                if workoutManager.plan != nil {
                    PlanView().tag(Page.plan)
                }
                if workoutManager.onTreadmill {
                    TreadmillDiagnosticsView().tag(Page.treadmill)
                }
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

                if let plan = workoutManager.plan {
                    Text(stepLine(plan))
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.cyan)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(heartRateText)
                        .font(.system(size: compact ? 40 : 48, weight: .semibold, design: .rounded).monospacedDigit())
                    Image(systemName: "heart.fill")
                        .font(.title3)
                }
                .foregroundStyle(statusColor)

                Text(targetLine)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                if let cue = workoutManager.lastCue, context.date.timeIntervalSince(cue.date) < 30 {
                    Label(cue.advice.message(for: activity), systemImage: cue.advice.symbolName)
                        .font(.footnote.weight(.semibold))
                        .padding(.vertical, 4)
                        .padding(.horizontal, 8)
                        .background(color(for: cue.advice).opacity(0.35), in: Capsule())
                }

                if workoutManager.onTreadmill {
                    Text(treadmillLine)
                        .font(.footnote.monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if let notice = workoutManager.treadmillNotice {
                        Text(notice)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                } else {
                    Text("\(RitmoFormat.pace(metersPerSecond: workoutManager.speed)) /km · \(RitmoFormat.distance(meters: workoutManager.shownDistance))")
                        .font(.footnote.monospacedDigit())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding()
        }
    }

    /// Meno spazio per il battito quando ci sono fasi o tapis roulant.
    private var compact: Bool {
        workoutManager.plan != nil || workoutManager.onTreadmill
    }

    /// "8,5 km/h · 2,48 km · auto".
    private var treadmillLine: String {
        guard let speed = workoutManager.treadmill.reading.speed else {
            return RitmoFormat.distance(meters: workoutManager.shownDistance)
        }
        let line = "\(RitmoFormat.speed(speed)) · \(RitmoFormat.distance(meters: workoutManager.shownDistance))"
        return workoutManager.isAutoSpeedActive ? line + " · auto" : line
    }

    /// "Ripetuta 2 di 6 · 01:23" oppure "Allenamento completato".
    private func stepLine(_ plan: WorkoutPlan) -> String {
        guard let step = plan.currentStep else { return "Allenamento completato" }
        guard let remaining = workoutManager.stepRemaining else { return step.label }
        return "\(step.label) · \(remaining.text)"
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
        case .steady where coach.configuration.ceilingOnly:
            // Fase "Tempo": nessuna fascia, solo il limite vicino a quello di sicurezza.
            return "Senza fascia · Z\(workoutManager.currentZone)"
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

/// Alla fine delle ripetute: "Ne vuoi un'altra?". Resta finché non rispondi o finisce la
/// fase (di solito l'ultimo recupero); poi si prosegue con il piano.
/// Il doppio tap con le dita (Watch Series 9 e successivi, Ultra 2) vale come "Sì".
private struct RepeatQuestionView: View {
    @Environment(WorkoutManager.self) private var workoutManager
    let question: RepeatQuestion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(spacing: 8) {
                Text(statusLine)
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.cyan)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(question.title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("Ne vuoi un'altra?")
                    .font(.body)
                HStack(spacing: 8) {
                    Button("No") {
                        workoutManager.answerRepeatQuestion(more: false)
                    }
                    Button("Sì") {
                        workoutManager.answerRepeatQuestion(more: true)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .modifier(DoubleTapAnswer())
                }
            }
            .frame(maxWidth: .infinity)
            .scenePadding(.horizontal)
        }
    }

    /// "Recupero · 01:43 · 128 bpm".
    private var statusLine: String {
        var parts: [String] = []
        if let step = workoutManager.plan?.currentStep { parts.append(step.label) }
        if let remaining = workoutManager.stepRemaining { parts.append(remaining.text) }
        if workoutManager.heartRate > 0 { parts.append("\(Int(workoutManager.heartRate.rounded())) bpm") }
        return parts.joined(separator: " · ")
    }
}

/// Doppio tap = pulsante principale (da watchOS 11, sui Watch che lo supportano).
private struct DoubleTapAnswer: ViewModifier {
    func body(content: Content) -> some View {
        if #available(watchOS 11.0, *) {
            content.handGestureShortcut(.primaryAction)
        } else {
            content
        }
    }
}

/// Elenco delle fasi: fatte, in corso e da fare.
private struct PlanView: View {
    @Environment(WorkoutManager.self) private var workoutManager

    var body: some View {
        if let plan = workoutManager.plan {
            ScrollViewReader { proxy in
                List {
                    ForEach(plan.steps, id: \.number) { step in
                        HStack(spacing: 8) {
                            Image(systemName: symbol(for: step, in: plan))
                                .foregroundStyle(color(for: step, in: plan))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(step.label)
                                    .font(.footnote.weight(.semibold))
                                Text("\(step.activity.title) \(step.length.shortText) · \(step.targetText)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                if workoutManager.usesAutoSpeed, let speed = step.speed {
                                    Text(speed.text)
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                        .opacity(step.number <= plan.completedSteps ? 0.5 : 1)
                        .id(step.number)
                    }
                }
                .onAppear {
                    proxy.scrollTo(min(plan.currentIndex + 1, plan.steps.count), anchor: .top)
                }
            }
        }
    }

    private func isCurrent(_ step: PlannedStep, in plan: WorkoutPlan) -> Bool {
        plan.currentStep?.number == step.number
    }

    private func symbol(for step: PlannedStep, in plan: WorkoutPlan) -> String {
        if step.number <= plan.completedSteps { return "checkmark.circle.fill" }
        return isCurrent(step, in: plan) ? "play.circle.fill" : "circle"
    }

    private func color(for step: PlannedStep, in plan: WorkoutPlan) -> Color {
        if step.number <= plan.completedSteps { return .green }
        return isCurrent(step, in: plan) ? .cyan : .secondary
    }
}

/// Cosa si dicono Watch e tapis roulant: serve a capire dove si ferma il collegamento.
private struct TreadmillDiagnosticsView: View {
    @Environment(WorkoutManager.self) private var workoutManager
    @State private var sent = false

    var body: some View {
        List {
            Section {
                Button(sent ? "Inviata all'iPhone" : "Invia all'iPhone") {
                    workoutManager.sendTreadmillDiagnostics()
                    sent = true
                }
            } footer: {
                Text("Sull'iPhone: Profilo → Tapis roulant → Diagnostica.")
            }
            Section("Diagnostica") {
                ForEach(Array(workoutManager.treadmillDiagnostics.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 11, design: .monospaced))
                }
            }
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
