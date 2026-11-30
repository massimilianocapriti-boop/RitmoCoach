import Foundation
import HealthKit
import Observation
import RitmoCore

/// Riepilogo mostrato a fine allenamento.
struct WorkoutSummaryData: Equatable {
    let title: String
    let duration: TimeInterval
    let distance: Double
    let averageHeartRate: Double
    let activeEnergy: Double
    let timeInTargetFraction: Double
    /// Solo per gli allenamenti personalizzati, es. "8 di 14".
    let stepsText: String?
}

/// Gestisce la sessione di allenamento HealthKit, legge i sensori in tempo reale
/// e passa il battito al `CoachEngine`, che decide se accelerare o rallentare.
/// Negli allenamenti personalizzati fa anche avanzare le fasi (`WorkoutPlan`).
@MainActor
@Observable
final class WorkoutManager: NSObject {
    private(set) var workout: WorkoutChoice?
    /// Fasi dell'allenamento personalizzato in corso; `nil` per quelli pronti.
    private(set) var plan: WorkoutPlan?
    private(set) var profile: HeartRateProfile?
    private(set) var sessionState: HKWorkoutSessionState = .notStarted
    private(set) var heartRate: Double = 0
    private(set) var averageHeartRate: Double = 0
    private(set) var activeEnergy: Double = 0
    private(set) var distance: Double = 0
    private(set) var coach: CoachEngine?
    private(set) var lastCue: CoachCue?
    private(set) var summary: WorkoutSummaryData?
    private(set) var errorMessage: String?
    /// Allenamento al chiuso, collegato al tapis roulant.
    private(set) var onTreadmill = false
    /// Ultima velocità chiesta al tapis roulant.
    private(set) var lastSpeedChange: SpeedChange?

    private var runningSpeed: Double?
    private var derivedSpeed: Double?

    /// Velocità in m/s: dal sensore se disponibile, altrimenti calcolata dalla distanza.
    var speed: Double? { runningSpeed ?? derivedSpeed }

    var currentZone: Int { profile?.zone(for: heartRate) ?? 0 }

    /// Quanto manca alla fine della fase in corso (allenamenti personalizzati).
    var stepRemaining: StepRemaining? {
        plan?.remaining(activeTime: builder?.elapsedTime ?? 0, distance: planDistance)
    }

    /// "Ne vuoi un'altra?" alla fine delle ripetute: si risponde sul Watch.
    var repeatQuestion: RepeatQuestion? { plan?.repeatQuestion }

    /// Distanza da mostrare: sul tapis roulant quella del nastro, più precisa del polso.
    var shownDistance: Double {
        onTreadmill && treadmill.distance.hasData ? treadmill.distance.total : distance
    }

    /// Distanza per le fasi a distanza. Resta sulla stessa fonte per tutto l'allenamento.
    private var planDistance: Double {
        onTreadmill ? treadmill.distance.total : distance
    }

    /// Allenamento sul tapis roulant con la velocità automatica (anche se ora è in pausa).
    var usesAutoSpeed: Bool {
        onTreadmill && speedController != nil
    }

    /// Il Watch sta regolando la velocità del nastro: non dice "accelera" o "rallenta".
    var isAutoSpeedActive: Bool {
        guard let speedController, treadmill.canSetSpeed else { return false }
        return !speedController.isPausedByUser(at: Date())
    }

    /// Riga di stato del tapis roulant; `nil` se non c'è niente da segnalare.
    var treadmillNotice: String? {
        guard onTreadmill else { return nil }
        guard treadmill.status == .ready, treadmill.reading.speed != nil else { return treadmill.statusText }
        guard let speedController else { return nil }
        if speedController.isPausedByUser(at: Date()) { return "Auto in pausa: velocità cambiata a mano" }
        if !treadmill.canControl { return "Solo lettura: velocità manuale" }
        if !treadmill.reading.isManualMode { return "Metti il tapis roulant in manuale" }
        if !treadmill.reading.isRunning { return "Nastro fermo" }
        return nil
    }

    @ObservationIgnored private let healthStore = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private(set) var builder: HKLiveWorkoutBuilder?
    @ObservationIgnored private let feedback = CoachFeedback()
    /// Collegamento Bluetooth con il tapis roulant (osservabile a parte).
    @ObservationIgnored let treadmill = TreadmillLink()
    /// Manda all'iPhone la diagnostica del tapis roulant (collegato da `AppDelegate`).
    @ObservationIgnored var onTreadmillLog: (([String]) -> Void)?
    @ObservationIgnored private var speedController: TreadmillSpeedController?
    @ObservationIgnored private var distanceSamples: [(date: Date, meters: Double)] = []
    /// Dopo un avvio dall'iPhone, fino a quando si può ancora sostituire
    /// l'allenamento provvisorio con quello scelto sull'iPhone.
    @ObservationIgnored private var provisionalUntil: Date?
    /// Controlla ogni secondo se la fase in corso è finita.
    @ObservationIgnored private var planTimer: Task<Void, Never>?

    // MARK: - Autorizzazioni

    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let share: Set<HKSampleType> = [HKObjectType.workoutType()]
        let read: Set<HKObjectType> = [
            HKObjectType.workoutType(),
            HKQuantityType(.heartRate),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.distanceWalkingRunning),
            HKQuantityType(.runningSpeed),
        ]
        do {
            try await healthStore.requestAuthorization(toShare: share, read: read)
        } catch {
            errorMessage = "Accesso a Salute non riuscito: \(error.localizedDescription)"
        }
    }

    // MARK: - Controllo della sessione

    func start(_ workout: WorkoutChoice, settings: AppSettings, onTreadmill: Bool = false) async {
        guard session == nil else { return }
        provisionalUntil = nil

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = workout.activity == .running ? .running : .walking
        configuration.locationType = onTreadmill ? .indoor : .outdoor

        do {
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: configuration)
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder

            resetMetrics()
            profile = settings.profile
            feedback.configure(settings.preferences)
            feedback.prepare()
            startTreadmill(onTreadmill, settings: settings)

            let startDate = Date()
            setUp(workout, settings: settings, startTime: 0, startDistance: 0, at: startDate)
            session.startActivity(with: startDate)
            try await builder.beginCollection(at: startDate)
        } catch {
            errorMessage = "Impossibile avviare l'allenamento: \(error.localizedDescription)"
            stopPlanTimer()
            stopTreadmill()
            session = nil
            builder = nil
            self.workout = nil
            plan = nil
            coach = nil
        }
    }

    /// Prepara coach e fasi per un allenamento. Per quelli personalizzati annuncia
    /// la prima fase e avvia il controllo delle fasi.
    private func setUp(
        _ workout: WorkoutChoice,
        settings: AppSettings,
        startTime: TimeInterval,
        startDistance: Double,
        at date: Date
    ) {
        var engine = CoachEngine(configuration: workout.configuration(for: settings.profile, preferences: settings.preferences))
        let plan = workout.plan(for: settings.profile, startTime: startTime, startDistance: startDistance)
        if let step = plan?.currentStep {
            engine.beginStep(step, at: date)
            var text = step.announcement
            // Di solito il nastro non è ancora collegato: la velocità della prima fase
            // resta in sospeso e si manda appena il nastro gira.
            if let change = treadmillStepChange(step, previous: nil, at: date) {
                text += " \(change.announcement)."
            }
            feedback.announceStep(text)
        }
        self.workout = workout
        self.plan = plan
        coach = engine
        lastCue = nil
        if plan != nil {
            startPlanTimer()
        } else {
            stopPlanTimer()
        }
    }

    /// Avvio chiesto dall'iPhone. HealthKit dice solo se è corsa o camminata: se la
    /// scelta precisa non è ancora arrivata, parte con un allenamento provvisorio
    /// della stessa attività e lo sostituisce appena arriva (vedi `adopt`).
    func startFromPhone(configuration: HKWorkoutConfiguration, settings: AppSettings, request: StartRequest?) async {
        guard session == nil else { return }
        let activity: ActivityKind = configuration.activityType == .walking ? .walking : .running
        // L'iPhone chiede "al chiuso" quando l'allenamento è sul tapis roulant.
        let onTreadmill = configuration.locationType == .indoor
        if let request, request.isFresh(), request.workout.activity == activity {
            await start(request.workout, settings: settings, onTreadmill: onTreadmill)
        } else {
            await start(.preset(.defaultGoal(for: activity)), settings: settings, onTreadmill: onTreadmill)
            if session != nil {
                provisionalUntil = Date().addingTimeInterval(60)
            }
        }
    }

    /// È arrivato l'allenamento scelto sull'iPhone: se quello in corso è provvisorio,
    /// aggiorna obiettivo, coach e fasi senza fermare la sessione.
    func adopt(_ request: StartRequest, settings: AppSettings) {
        guard let current = workout,
              let until = provisionalUntil, Date() < until,
              request.isFresh(),
              request.workout.activity == current.activity else { return }
        provisionalUntil = nil
        guard request.workout != current else { return }
        setUp(
            request.workout,
            settings: settings,
            startTime: builder?.elapsedTime ?? 0,
            startDistance: planDistance,
            at: Date()
        )
    }

    func togglePause() {
        switch sessionState {
        case .running: session?.pause()
        case .paused: session?.resume()
        default: break
        }
    }

    func end() {
        session?.end()
    }

    func dismissSummary() {
        provisionalUntil = nil
        stopPlanTimer()
        stopTreadmill()
        onTreadmill = false
        summary = nil
        workout = nil
        plan = nil
        coach = nil
        lastCue = nil
        sessionState = .notStarted
    }

    func clearError() {
        errorMessage = nil
    }

    // MARK: - Fasi degli allenamenti personalizzati

    private func startPlanTimer() {
        planTimer?.cancel()
        planTimer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.advancePlan()
            }
        }
    }

    private func stopPlanTimer() {
        planTimer?.cancel()
        planTimer = nil
    }

    /// In pausa il tempo di allenamento si ferma, quindi anche le fasi.
    private func advancePlan() {
        guard sessionState == .running, var progress = plan, let builder else { return }
        let previous = progress.currentStep
        guard let event = progress.update(activeTime: builder.elapsedTime, distance: planDistance) else { return }
        plan = progress
        lastCue = nil
        switch event {
        case .stepStarted(let step):
            let now = Date()
            coach?.beginStep(step, at: now)
            var text = step.announcement
            if let change = treadmillStepChange(step, previous: previous, at: now) {
                text += " \(change.announcement)."
            }
            // Ultimo recupero delle ripetute: nella stessa frase si chiede se farne un'altra.
            let question = progress.repeatQuestion
            if let question {
                text += " \(question.spokenText)"
            }
            feedback.announceStep(text, asking: question != nil)
        case .completed:
            coach?.finishPlan()
            feedback.announceCompletion(WorkoutPlan.completionMessage)
        }
    }

    /// Risposta alla domanda sulle ripetute. "Sì" aggiunge una ripetuta dopo la fase in
    /// corso; "no" lascia il piano com'è. Senza risposta, finita la fase si prosegue.
    func answerRepeatQuestion(more: Bool) {
        guard var progress = plan, progress.repeatQuestion != nil else { return }
        if more {
            progress.addRound()
        } else {
            progress.declineMoreRounds()
        }
        plan = progress
        feedback.confirm(more ? RepeatQuestion.acceptedText : RepeatQuestion.declinedText)
    }

    // MARK: - Dati in arrivo

    fileprivate func apply(_ metrics: LiveMetrics) {
        if let value = metrics.averageHeartRate { averageHeartRate = value }
        if let value = metrics.activeEnergy { activeEnergy = value }
        if let value = metrics.runningSpeed { runningSpeed = value }
        if let value = metrics.distance { updateDistance(value) }
        if let value = metrics.heartRate {
            heartRate = value
            coachHeartRate(value, at: metrics.heartRateDate ?? .now)
        }
    }

    private func coachHeartRate(_ bpm: Double, at date: Date) {
        guard sessionState == .running, var engine = coach else { return }
        let cue = engine.process(heartRate: bpm, at: date)
        coach = engine
        let change = adjustTreadmill(engine, at: date)

        if let cue, !(isAutoSpeedActive && (cue.advice == .speedUp || cue.advice == .slowDown)) {
            lastCue = cue
            // Battito troppo alto: si dice che il nastro sta rallentando, invece di "fermati".
            let safetyText = cue.advice == .stop && change?.reason == .safety ? change.map { "\($0.announcement)." } : nil
            feedback.deliver(cue, activity: engine.currentActivity, spokenOverride: safetyText)
            if safetyText != nil { return }
        }
        if let change {
            feedback.announceSpeed("\(change.announcement).", faster: change.reason == .faster)
        }
    }

    // MARK: - Tapis roulant

    private func startTreadmill(_ enabled: Bool, settings: AppSettings) {
        onTreadmill = enabled
        lastSpeedChange = nil
        speedController = enabled && settings.treadmill.autoSpeed
            ? TreadmillSpeedController(preferences: settings.treadmill)
            : nil
        guard enabled else { return }
        treadmill.onReading = { [weak self] reading in
            self?.treadmillUpdated(reading)
        }
        treadmill.connect()
        let preferences = settings.treadmill
        treadmill.note(preferences.autoSpeed
            ? "Velocità automatica attiva: massima \(RitmoFormat.speed(preferences.maxSpeed)), sicurezza \(RitmoFormat.speed(preferences.safeSpeed))"
            : "Velocità automatica spenta: solo lettura")
    }

    /// Diagnostica del collegamento: stato, cifratura e ultimi eventi.
    var treadmillDiagnostics: [String] {
        var lines = [
            treadmill.statusText,
            "Dispositivo: \(treadmill.deviceName ?? "nessuno")",
            treadmill.cipherSummary,
            "Messaggi ricevuti: \(treadmill.packetsReceived), con dati: \(treadmill.dataMessages)",
        ]
        if let speed = treadmill.reading.speed {
            lines.append("Velocità \(RitmoFormat.speed(speed)), stato \(treadmill.reading.runState ?? -1), modalità \(treadmill.reading.controlMode ?? -1)")
        }
        return lines + treadmill.log
    }

    func sendTreadmillDiagnostics() {
        onTreadmillLog?(treadmillDiagnostics)
    }

    private func stopTreadmill() {
        treadmill.onReading = nil
        treadmill.disconnect()
        speedController = nil
    }

    private func treadmillUpdated(_ reading: TreadmillReading) {
        guard let speed = reading.speed, speedController != nil else { return }
        let now = Date()
        let wasPaused = speedController?.isPausedByUser(at: now) ?? false
        speedController?.observe(speed: speed, at: now)
        if !wasPaused, speedController?.isPausedByUser(at: now) == true {
            // O l'utente ha usato i tasti, o il nastro non ha eseguito il comando.
            treadmill.note("Auto in pausa 1 minuto: la velocità letta (\(RitmoFormat.speed(speed))) non è quella chiesta")
        }
    }

    private static func describe(_ reason: SpeedChangeReason) -> String {
        switch reason {
        case .faster: return "battito basso"
        case .slower: return "battito alto"
        case .safety: return "sicurezza"
        case .newStep: return "nuova fase"
        }
    }

    /// Velocità automatica dopo un nuovo battito.
    private func adjustTreadmill(_ engine: CoachEngine, at date: Date) -> SpeedChange? {
        guard speedController != nil, treadmill.canSetSpeed,
              let speed = treadmill.reading.speed,
              let snapshot = engine.snapshot(at: date),
              let change = speedController?.adjust(for: snapshot, currentSpeed: speed, at: date),
              treadmill.setSpeed(change.speed, note: "\(Self.describe(change.reason)), battito \(Int(snapshot.heartRate.rounded()))")
        else { return nil }
        lastSpeedChange = change
        return change
    }

    /// Velocità all'inizio di una fase di un allenamento personalizzato.
    private func treadmillStepChange(_ step: PlannedStep, previous: PlannedStep?, at date: Date) -> SpeedChange? {
        guard speedController != nil else { return nil }
        // Il regolatore deve sapere della fase anche quando ora non si può comandare il
        // nastro (velocità 0): così ne applica i limiti e la velocità di partenza dopo.
        let speed = treadmill.canSetSpeed ? (treadmill.reading.speed ?? 0) : 0
        if let range = step.speed {
            treadmill.note("Fase \(step.number): velocità scelta \(range.text)")
        }
        guard let change = speedController?.beginStep(step, after: previous, currentSpeed: speed, at: date),
              treadmill.setSpeed(change.speed, note: Self.describe(change.reason))
        else { return nil }
        lastSpeedChange = change
        return change
    }

    private func updateDistance(_ meters: Double) {
        distance = meters
        let now = Date()
        distanceSamples.append((now, meters))
        distanceSamples.removeAll { now.timeIntervalSince($0.date) > 60 }
        if let first = distanceSamples.first {
            let interval = now.timeIntervalSince(first.date)
            if interval >= 15 { derivedSpeed = (meters - first.meters) / interval }
        }
    }

    private func resetMetrics() {
        heartRate = 0
        averageHeartRate = 0
        activeEnergy = 0
        distance = 0
        runningSpeed = nil
        derivedSpeed = nil
        distanceSamples = []
        lastCue = nil
        summary = nil
        errorMessage = nil
    }

    fileprivate func handleStateChange(to state: HKWorkoutSessionState, at date: Date) async {
        sessionState = state
        guard state == .ended, let builder else { return }
        stopPlanTimer()
        let finalDistance = shownDistance
        if onTreadmill { sendTreadmillDiagnostics() }
        stopTreadmill()

        var workout: HKWorkout?
        do {
            try await builder.endCollection(at: date)
            workout = try await builder.finishWorkout()
        } catch {
            errorMessage = "Salvataggio in Salute non riuscito: \(error.localizedDescription)"
        }
        feedback.finish()

        summary = WorkoutSummaryData(
            title: self.workout?.title ?? "Allenamento",
            duration: workout?.duration ?? builder.elapsedTime,
            distance: finalDistance,
            averageHeartRate: averageHeartRate,
            activeEnergy: activeEnergy,
            timeInTargetFraction: coach?.timeInTargetFraction ?? 0,
            stepsText: plan.map { "\($0.completedSteps) di \($0.steps.count)" }
        )
        session = nil
        self.builder = nil
    }

    fileprivate func handleFailure(_ message: String) {
        errorMessage = message
    }
}

// MARK: - HKWorkoutSessionDelegate

extension WorkoutManager: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        Task { @MainActor in
            await self.handleStateChange(to: toState, at: date)
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            self.handleFailure(message)
        }
    }
}

// MARK: - HKLiveWorkoutBuilderDelegate

extension WorkoutManager: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        var metrics = LiveMetrics()
        for type in collectedTypes {
            guard let quantityType = type as? HKQuantityType,
                  let statistics = workoutBuilder.statistics(for: quantityType) else { continue }

            switch quantityType {
            case HKQuantityType(.heartRate):
                let bpm = HKUnit.count().unitDivided(by: .minute())
                metrics.heartRate = statistics.mostRecentQuantity()?.doubleValue(for: bpm)
                metrics.heartRateDate = statistics.mostRecentQuantityDateInterval()?.end
                metrics.averageHeartRate = statistics.averageQuantity()?.doubleValue(for: bpm)
            case HKQuantityType(.activeEnergyBurned):
                metrics.activeEnergy = statistics.sumQuantity()?.doubleValue(for: .kilocalorie())
            case HKQuantityType(.distanceWalkingRunning):
                metrics.distance = statistics.sumQuantity()?.doubleValue(for: .meter())
            case HKQuantityType(.runningSpeed):
                metrics.runningSpeed = statistics.mostRecentQuantity()?.doubleValue(for: .meter().unitDivided(by: .second()))
            default:
                break
            }
        }

        let update = metrics
        Task { @MainActor in
            self.apply(update)
        }
    }
}
