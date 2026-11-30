import XCTest
@testable import RitmoCore

final class CustomWorkoutTests: XCTestCase {
    /// 40 anni, 60 a riposo: FC massima 180, limite di sicurezza 171.
    private let profile = HeartRateProfile(age: 40, restingHeartRate: 60)

    /// 10 min riscaldamento + 3 × (1000 m lavoro + 2 min recupero) + 5 min defaticamento camminando.
    private func sampleWorkout() -> CustomWorkout {
        CustomWorkout(name: "  Prova  ", blocks: [
            WorkoutBlock(steps: [
                WorkoutStep(kind: .warmUp, activity: .running, length: .time(seconds: 600), target: .zone(2)),
            ]),
            WorkoutBlock(repeats: 3, steps: [
                WorkoutStep(kind: .work, activity: .running, length: .distance(meters: 1000), target: .zone(4)),
                WorkoutStep(kind: .recovery, activity: .running, length: .time(seconds: 120), target: .zone(1)),
            ]),
            WorkoutBlock(steps: [
                WorkoutStep(kind: .coolDown, activity: .walking, length: .time(seconds: 300), target: .zone(1)),
            ]),
        ])
    }

    private func step(_ number: Int, _ length: StepLength) -> PlannedStep {
        PlannedStep(
            number: number,
            label: "Lavoro",
            kind: .work,
            activity: .running,
            length: length,
            target: 130...145,
            intensity: .heartRate(lower: 130, upper: 145)
        )
    }

    // MARK: - Fasi e obiettivi

    func testPlannedStepsExpandRepeatsWithLabels() {
        let steps = sampleWorkout().plannedSteps(for: profile)
        XCTAssertEqual(steps.map(\.label), [
            "Riscaldamento",
            "Ripetuta 1 di 3", "Recupero",
            "Ripetuta 2 di 3", "Recupero",
            "Ripetuta 3 di 3", "Recupero",
            "Defaticamento",
        ])
        XCTAssertEqual(steps.map(\.number), Array(1...8))
        XCTAssertEqual(steps.map(\.allowsSpeedUp), [false, true, false, true, false, true, false, false])
        XCTAssertEqual(steps.map { $0.repeatPosition?.round }, [nil, 1, 1, 2, 2, 3, 3, nil])
        XCTAssertEqual(steps.map { $0.repeatPosition?.isLastOfRound }, [nil, false, true, false, true, false, true, nil])
    }

    func testTargetsFollowZonesAndSafetyLimit() {
        let workout = sampleWorkout()
        let steps = workout.plannedSteps(for: profile)
        XCTAssertEqual(steps[0].target, 132...144)
        // Zona 4 = 156–168, ridotta a 166 dal limite di sicurezza (171 − 5).
        XCTAssertEqual(steps[1].target, 156...166)
        XCTAssertEqual(steps[2].target, 120...132)
        XCTAssertTrue(workout.blocks[1].steps[0].isLimitedBySafety(for: profile))
        XCTAssertFalse(workout.blocks[0].steps[0].isLimitedBySafety(for: profile))
        XCTAssertEqual(steps[1].targetText, "Z4 · 156–166 bpm")
    }

    func testManualHeartRateTarget() {
        let step = WorkoutStep(kind: .work, activity: .running, length: .time(seconds: 90), target: .heartRate(lower: 150, upper: 160))
        XCTAssertEqual(step.resolvedTarget(for: profile), 150...160)
        XCTAssertEqual(step.targetText(for: profile), "150–160 bpm")
        // Troppo vicino al limite di sicurezza: il limite alto scende a 166.
        let high = WorkoutStep(kind: .work, activity: .running, length: .time(seconds: 90), target: .heartRate(lower: 165, upper: 175))
        XCTAssertEqual(high.resolvedTarget(for: profile), 160...166)
    }

    func testTotalsAndSummary() {
        let workout = sampleWorkout()
        XCTAssertEqual(workout.displayName, "Prova")
        XCTAssertEqual(workout.activity, .running)
        XCTAssertEqual(workout.stepCount, 8)
        XCTAssertEqual(workout.totalDuration, 1260)
        XCTAssertEqual(workout.totalDistance, 3000)
        XCTAssertEqual(workout.summary, "8 fasi · 21 min · 3 km")
    }

    func testAnnouncements() {
        let steps = sampleWorkout().plannedSteps(for: profile)
        XCTAssertEqual(steps[0].announcement, "Riscaldamento: corri 10 minuti, zona 2.")
        XCTAssertEqual(steps[1].announcement, "Ripetuta 1 di 3: corri 1 chilometro, zona 4.")
        XCTAssertEqual(steps[2].announcement, "Recupero: corri 2 minuti, zona 1.")
        XCTAssertEqual(steps[7].announcement, "Defaticamento: cammina 5 minuti, zona 1.")

        let manual = CustomWorkout(name: "", blocks: [WorkoutBlock(steps: [
            WorkoutStep(kind: .work, activity: .running, length: .time(seconds: 90), target: .heartRate(lower: 150, upper: 160)),
        ])])
        XCTAssertEqual(manual.plannedSteps(for: profile).first?.announcement, "Lavoro: corri 1 minuto e 30 secondi, tra 150 e 160 battiti.")
        XCTAssertEqual(manual.displayName, "Allenamento personalizzato")
    }

    func testLengthTexts() {
        XCTAssertEqual(StepLength.time(seconds: 90).shortText, "1 min 30 s")
        XCTAssertEqual(StepLength.time(seconds: 180).shortText, "3 min")
        XCTAssertEqual(StepLength.time(seconds: 45).shortText, "45 s")
        XCTAssertEqual(StepLength.time(seconds: 61).spokenText, "1 minuto e 1 secondo")
        XCTAssertEqual(StepLength.distance(meters: 400).shortText, "400 m")
        XCTAssertEqual(StepLength.distance(meters: 1000).shortText, "1 km")
        XCTAssertEqual(StepLength.distance(meters: 1500).shortText, "1,5 km")
        XCTAssertEqual(StepLength.distance(meters: 1050).shortText, "1,05 km")
        XCTAssertEqual(StepLength.distance(meters: 400).spokenText, "400 metri")
        XCTAssertEqual(StepLength.distance(meters: 2250).spokenText, "2,25 chilometri")
        XCTAssertEqual(StepRemaining.time(82.3).text, "01:23")
        XCTAssertEqual(StepRemaining.distance(349.2).text, "350 m")
    }

    func testSanitizedValues() {
        XCTAssertEqual(StepLength.time(seconds: 0).sanitized, .time(seconds: 15))
        XCTAssertEqual(StepLength.distance(meters: 10).sanitized, .distance(meters: 100))
        XCTAssertEqual(IntensityTarget.zone(9).sanitized, .zone(5))
        XCTAssertEqual(IntensityTarget.heartRate(lower: 170, upper: 150).sanitized, .heartRate(lower: 150, upper: 170))
        var block = WorkoutBlock(repeats: 0, steps: [WorkoutStep.newStep(after: nil)])
        XCTAssertEqual(CustomWorkout(name: "x", blocks: [block]).stepCount, 1)
        block.repeats = 99
        XCTAssertEqual(CustomWorkout(name: "x", blocks: [block]).stepCount, 30)
    }

    func testTemplates() {
        for template in WorkoutTemplate.allCases {
            let workout = template.make()
            XCTAssertTrue(workout.hasSteps, template.rawValue)
            XCTAssertEqual(workout.name, template.title)
            let steps = workout.plannedSteps(for: profile)
            XCTAssertEqual(steps.count, workout.stepCount, template.rawValue)
            for step in steps {
                XCTAssertLessThan(step.target.upperBound, profile.safetyLimit, template.rawValue)
            }
        }
        XCTAssertEqual(WorkoutTemplate.intervals.make().stepCount, 14)
        XCTAssertEqual(WorkoutTemplate.walkIntervals.make().activity, .walking)
        XCTAssertEqual(WorkoutTemplate.runWalk.make().activity, .running)
        XCTAssertNotEqual(WorkoutTemplate.intervals.make().id, WorkoutTemplate.intervals.make().id)
    }

    // MARK: - Avanzamento del piano

    func testPlanAdvancesByTimeAndDistance() {
        var plan = WorkoutPlan(steps: [step(1, .time(seconds: 60)), step(2, .distance(meters: 400)), step(3, .time(seconds: 30))])
        XCTAssertEqual(plan.currentStep?.number, 1)

        XCTAssertNil(plan.update(activeTime: 30, distance: 50))
        XCTAssertEqual(plan.remaining(activeTime: 30, distance: 50), .time(30))

        // Fine dei 60 s: la fase a distanza parte da 120 m.
        let second = plan.update(activeTime: 60, distance: 120)
        XCTAssertEqual(second, .stepStarted(plan.steps[1]))
        XCTAssertNil(plan.update(activeTime: 100, distance: 500))
        XCTAssertEqual(plan.remaining(activeTime: 100, distance: 500), .distance(20))

        // A 520 m finiscono i 400 m: l'ultima fase dura 30 s da qui.
        let third = plan.update(activeTime: 110, distance: 520)
        XCTAssertEqual(third, .stepStarted(plan.steps[2]))
        XCTAssertEqual(plan.remaining(activeTime: 125, distance: 530), .time(15))

        let end = plan.update(activeTime: 140, distance: 600)
        XCTAssertEqual(end, .completed)
        XCTAssertTrue(plan.isCompleted)
        XCTAssertNil(plan.currentStep)
        XCTAssertEqual(plan.completedSteps, 3)
        XCTAssertNil(plan.remaining(activeTime: 150, distance: 610))
        XCTAssertNil(plan.update(activeTime: 200, distance: 700))
    }

    func testTimedStepsDoNotAccumulateDelay() {
        var plan = WorkoutPlan(steps: [step(1, .time(seconds: 60)), step(2, .time(seconds: 60))])
        // L'aggiornamento arriva con 1 s di ritardo, ma la seconda fase finisce comunque a 120 s.
        let second = plan.update(activeTime: 61, distance: 0)
        XCTAssertEqual(second, .stepStarted(plan.steps[1]))
        XCTAssertNil(plan.update(activeTime: 119.5, distance: 0))
        XCTAssertEqual(plan.update(activeTime: 120, distance: 0), .completed)
    }

    func testLongGapSkipsFinishedSteps() {
        var plan = WorkoutPlan(steps: [step(1, .time(seconds: 10)), step(2, .time(seconds: 10)), step(3, .time(seconds: 10))])
        let event = plan.update(activeTime: 25, distance: 0)
        XCTAssertEqual(event, .stepStarted(plan.steps[2]))
        XCTAssertEqual(plan.currentIndex, 2)
        XCTAssertEqual(plan.remaining(activeTime: 25, distance: 0), .time(5))
    }

    func testPlanStartingLater() {
        // Allenamento adottato dopo 5 s di sessione e 12 m percorsi.
        var plan = WorkoutPlan(steps: [step(1, .time(seconds: 60)), step(2, .distance(meters: 100))], startTime: 5, startDistance: 12)
        XCTAssertNil(plan.update(activeTime: 60, distance: 100))
        let second = plan.update(activeTime: 65, distance: 110)
        XCTAssertEqual(second, .stepStarted(plan.steps[1]))
        XCTAssertEqual(plan.remaining(activeTime: 70, distance: 150), .distance(60))
    }

    // MARK: - Altre ripetute alla fine del blocco

    /// 1 min riscaldamento + N × (1 min lavoro in zona 4 + 30 s recupero) + 1 min defaticamento.
    /// Con N = 2: lavoro a 60 e 150 s, recupero a 120 e 210 s, defaticamento a 240 s.
    private func shortIntervals(repeats: Int = 2) -> CustomWorkout {
        CustomWorkout(name: "Ripetute", blocks: [
            WorkoutBlock(steps: [
                WorkoutStep(kind: .warmUp, activity: .running, length: .time(seconds: 60), target: .zone(2)),
            ]),
            WorkoutBlock(repeats: repeats, steps: [
                WorkoutStep(kind: .work, activity: .running, length: .time(seconds: 60), target: .zone(4)),
                WorkoutStep(kind: .recovery, activity: .walking, length: .time(seconds: 30), target: .zone(1)),
            ]),
            WorkoutBlock(steps: [
                WorkoutStep(kind: .coolDown, activity: .walking, length: .time(seconds: 60), target: .zone(1)),
            ]),
        ])
    }

    func testAsksForAnotherRepeatInLastRecovery() throws {
        var plan = try XCTUnwrap(WorkoutChoice.custom(shortIntervals()).plan(for: profile))
        XCTAssertNil(plan.repeatQuestion) // riscaldamento
        for time in [60.0, 120, 150] {
            _ = plan.update(activeTime: time, distance: 0)
            XCTAssertNil(plan.repeatQuestion, "nessuna domanda a \(time) s")
        }

        // 210 s: inizia l'ultimo recupero, è il momento della domanda.
        _ = plan.update(activeTime: 210, distance: 0)
        let question = try XCTUnwrap(plan.repeatQuestion)
        XCTAssertEqual(question, RepeatQuestion(stepNumber: 5, rounds: 2, duringWork: false))
        XCTAssertEqual(question.title, "2 ripetute fatte")
        XCTAssertEqual(question.spokenText, "Ripetute finite: ne vuoi fare un'altra? Rispondi sul Watch.")

        // Sì: un giro in più dopo il recupero in corso, che non cambia.
        XCTAssertTrue(plan.addRound())
        XCTAssertNil(plan.repeatQuestion)
        XCTAssertEqual(plan.steps.map(\.label), [
            "Riscaldamento",
            "Ripetuta 1 di 3", "Recupero",
            "Ripetuta 2 di 3", "Recupero",
            "Ripetuta 3 di 3", "Recupero",
            "Defaticamento",
        ])
        XCTAssertEqual(plan.steps.map(\.number), Array(1...8))
        XCTAssertEqual(plan.currentStep?.number, 5)
        XCTAssertEqual(plan.remaining(activeTime: 220, distance: 0), .time(20))
        XCTAssertEqual(plan.steps[5].target, plan.steps[3].target)
        XCTAssertEqual(plan.steps[6].activity, .walking)
        XCTAssertEqual(plan.steps[5].repeatPosition?.round, 3)

        // 240 s: parte la ripetuta in più.
        let extra = plan.update(activeTime: 240, distance: 0)
        XCTAssertEqual(extra, .stepStarted(plan.steps[5]))
        XCTAssertEqual(plan.currentStep?.announcement, "Ripetuta 3 di 3: corri 1 minuto, zona 4.")
        XCTAssertNil(plan.repeatQuestion)

        // 300 s: nel recupero nuovo si richiede. No: si passa al defaticamento.
        _ = plan.update(activeTime: 300, distance: 0)
        XCTAssertEqual(plan.repeatQuestion, RepeatQuestion(stepNumber: 7, rounds: 3, duringWork: false))
        plan.declineMoreRounds()
        XCTAssertNil(plan.repeatQuestion)
        XCTAssertFalse(plan.addRound())
        XCTAssertEqual(plan.steps.count, 8)
        let coolDown = plan.update(activeTime: 330, distance: 0)
        XCTAssertEqual(coolDown, .stepStarted(plan.steps[7]))
        XCTAssertEqual(plan.currentStep?.kind, .coolDown)
        XCTAssertEqual(plan.update(activeTime: 390, distance: 0), .completed)
        XCTAssertEqual(plan.completedSteps, 8)
    }

    func testUnansweredQuestionEndsWithTheStep() throws {
        var plan = try XCTUnwrap(WorkoutChoice.custom(shortIntervals()).plan(for: profile))
        _ = plan.update(activeTime: 210, distance: 0)
        XCTAssertNotNil(plan.repeatQuestion)
        let next = plan.update(activeTime: 240, distance: 0)
        XCTAssertEqual(next, .stepStarted(plan.steps[5]))
        XCTAssertEqual(plan.currentStep?.kind, .coolDown)
        XCTAssertNil(plan.repeatQuestion)
        XCTAssertFalse(plan.addRound())
        XCTAssertEqual(plan.steps.count, 6)
    }

    func testBlockWithoutRecoveryAsksDuringLastRepeat() throws {
        // 3 × 1 min di lavoro di seguito: lavoro a 0, 60 e 120 s, defaticamento a 180 s.
        let workout = CustomWorkout(name: "Allunghi", blocks: [
            WorkoutBlock(repeats: 3, steps: [
                WorkoutStep(kind: .work, activity: .running, length: .time(seconds: 60), target: .zone(3)),
            ]),
            WorkoutBlock(steps: [
                WorkoutStep(kind: .coolDown, activity: .walking, length: .time(seconds: 60), target: .zone(1)),
            ]),
        ])
        var plan = try XCTUnwrap(WorkoutChoice.custom(workout).plan(for: profile))
        _ = plan.update(activeTime: 60, distance: 0)
        XCTAssertNil(plan.repeatQuestion)

        _ = plan.update(activeTime: 120, distance: 0)
        let question = try XCTUnwrap(plan.repeatQuestion)
        XCTAssertTrue(question.duringWork)
        XCTAssertEqual(question.rounds, 3)
        XCTAssertEqual(question.title, "È l'ultima ripetuta")
        XCTAssertEqual(question.spokenText, "È l'ultima ripetuta: alla fine ne vuoi un'altra? Rispondi sul Watch.")

        XCTAssertTrue(plan.addRound())
        XCTAssertEqual(plan.currentStep?.label, "Ripetuta 3 di 4")
        XCTAssertEqual(plan.nextStep?.label, "Ripetuta 4 di 4")
        _ = plan.update(activeTime: 180, distance: 0)
        XCTAssertEqual(plan.repeatQuestion?.rounds, 4)
    }

    func testNoQuestionWithoutRepeatedWork() throws {
        // Progressivo: nessun blocco ripetuto (10, 10, 5 e 5 minuti).
        var progressive = try XCTUnwrap(WorkoutChoice.custom(WorkoutTemplate.progressive.make()).plan(for: profile))
        for time in [0.0, 600, 1200, 1500] {
            _ = progressive.update(activeTime: time, distance: 0)
            XCTAssertNil(progressive.repeatQuestion, "nessuna domanda a \(time) s")
        }

        // Blocco ripetuto senza fasi di lavoro.
        let easy = CustomWorkout(name: "Tranquillo", blocks: [
            WorkoutBlock(repeats: 2, steps: [
                WorkoutStep(kind: .recovery, activity: .walking, length: .time(seconds: 60), target: .zone(1)),
            ]),
        ])
        var plan = try XCTUnwrap(WorkoutChoice.custom(easy).plan(for: profile))
        _ = plan.update(activeTime: 60, distance: 0)
        XCTAssertEqual(plan.currentIndex, 1)
        XCTAssertNil(plan.repeatQuestion)
    }

    func testNoQuestionAfterThirtyRounds() throws {
        var plan = try XCTUnwrap(WorkoutChoice.custom(shortIntervals(repeats: 29)).plan(for: profile))
        // Recupero del giro 29: 60 + 28 × 90 + 60 = 2640 s.
        _ = plan.update(activeTime: 2640, distance: 0)
        XCTAssertEqual(plan.repeatQuestion?.rounds, 29)
        XCTAssertTrue(plan.addRound())
        // Recupero del giro 30: 60 + 29 × 90 + 60 = 2730 s. Basta domande.
        _ = plan.update(activeTime: 2730, distance: 0)
        XCTAssertEqual(plan.currentStep?.repeatPosition?.round, 30)
        XCTAssertEqual(plan.currentStep?.kind, .recovery)
        XCTAssertNil(plan.repeatQuestion)
    }

    func testExtraRoundOnlyChangesItsBlock() throws {
        // Blocco 1: lavoro 0, recupero 60, lavoro 90, recupero 150 (+ giro in più: 180, 240).
        let workout = CustomWorkout(name: "Due blocchi", blocks: [
            WorkoutBlock(repeats: 2, steps: [
                WorkoutStep(kind: .work, activity: .running, length: .time(seconds: 60), target: .zone(4)),
                WorkoutStep(kind: .recovery, activity: .running, length: .time(seconds: 30), target: .zone(1)),
            ]),
            WorkoutBlock(repeats: 2, steps: [
                WorkoutStep(kind: .work, activity: .running, length: .time(seconds: 30), target: .zone(5)),
                WorkoutStep(kind: .recovery, activity: .walking, length: .time(seconds: 30), target: .zone(1)),
            ]),
        ])
        var plan = try XCTUnwrap(WorkoutChoice.custom(workout).plan(for: profile))
        _ = plan.update(activeTime: 150, distance: 0)
        XCTAssertEqual(plan.repeatQuestion?.stepNumber, 4)
        XCTAssertTrue(plan.addRound())
        XCTAssertEqual(plan.steps.map(\.label), [
            "Ripetuta 1 di 3", "Recupero", "Ripetuta 2 di 3", "Recupero", "Ripetuta 3 di 3", "Recupero",
            "Ripetuta 1 di 2", "Recupero", "Ripetuta 2 di 2", "Recupero",
        ])

        // 240 s: recupero del giro in più, si richiede.
        _ = plan.update(activeTime: 240, distance: 0)
        XCTAssertEqual(plan.repeatQuestion?.stepNumber, 6)
        // Blocco 2 (da 270 s): lavoro 270, recupero 300, lavoro 330, recupero 360.
        _ = plan.update(activeTime: 360, distance: 0)
        XCTAssertEqual(plan.repeatQuestion, RepeatQuestion(stepNumber: 10, rounds: 2, duringWork: false))
    }

    // MARK: - Scelta dell'allenamento

    func testCustomChoiceStartsWithFirstStep() {
        let choice = WorkoutChoice.custom(WorkoutTemplate.intervals.make())
        let configuration = choice.configuration(for: profile, preferences: CoachPreferences(warmUpMinutes: 5))
        XCTAssertEqual(configuration.target, 132...144) // riscaldamento in zona 2
        XCTAssertEqual(configuration.warmUp, 0)
        XCTAssertFalse(configuration.allowsSpeedUp)
        XCTAssertEqual(configuration.mode, .steady)
        XCTAssertEqual(choice.activity, .running)
        XCTAssertEqual(choice.plan(for: profile)?.steps.count, 14)
        XCTAssertEqual(choice.targetDescription(for: profile), "14 fasi · 45 min")
    }

    func testPresetChoiceMatchesGoal() {
        let choice = WorkoutChoice.preset(.easyRun)
        XCTAssertNil(choice.plan(for: profile))
        XCTAssertEqual(choice.configuration(for: profile), WorkoutGoal.easyRun.configuration(for: profile))
        XCTAssertEqual(choice.title, "Corsa lenta")
        XCTAssertNil(choice.customWorkout)
    }

    func testEmptyCustomWorkoutFallsBack() {
        let empty = CustomWorkout(name: "", blocks: [WorkoutBlock(steps: [])])
        XCTAssertFalse(empty.hasSteps)
        XCTAssertNil(WorkoutChoice.custom(empty).plan(for: profile))
        XCTAssertEqual(WorkoutChoice.custom(empty).configuration(for: profile), WorkoutGoal.briskWalk.configuration(for: profile))
    }

    // MARK: - Salvataggio

    func testSettingsWithCustomWorkoutsRoundTrip() throws {
        var settings = AppSettings()
        settings.customWorkouts = [sampleWorkout(), WorkoutTemplate.progressive.make()]
        let decoded = try AppSettings.decoded(from: settings.encoded())
        XCTAssertEqual(decoded, settings)
    }

    func testReadsSettingsSavedByPreviousVersion() throws {
        let old = #"{"profile":{"age":52,"restingHeartRate":58},"preferences":{"voiceEnabled":false,"hapticsEnabled":true,"announceHeartRate":true,"warmUpMinutes":4}}"#
        let decoded = try AppSettings.decoded(from: Data(old.utf8))
        XCTAssertEqual(decoded.profile.age, 52)
        XCTAssertEqual(decoded.profile.restingHeartRate, 58)
        XCTAssertEqual(decoded.preferences.warmUpMinutes, 4)
        XCTAssertFalse(decoded.preferences.voiceEnabled)
        XCTAssertTrue(decoded.customWorkouts.isEmpty)
    }

    // MARK: - Velocità del tapis roulant per fase

    func testStepSpeedValues() {
        XCTAssertEqual(StepSpeed(minimum: 9, maximum: 8.04).sanitized, StepSpeed(minimum: 8, maximum: 8))
        XCTAssertEqual(StepSpeed(minimum: 0.2, maximum: 15).sanitized, StepSpeed(minimum: 1, maximum: 12))
        XCTAssertEqual(StepSpeed(minimum: 6.5, maximum: 8).text, "6,5–8 km/h")
        XCTAssertEqual(StepSpeed(minimum: 5, maximum: 5).text, "5 km/h")
        XCTAssertTrue(StepSpeed(minimum: 5, maximum: 5).isFixed)
        XCTAssertEqual(StepSpeed.suggested(for: .running, maxSpeed: 10), StepSpeed(minimum: 6.5, maximum: 8))
        XCTAssertEqual(StepSpeed.suggested(for: .running, maxSpeed: 7), StepSpeed(minimum: 5.5, maximum: 7))
        XCTAssertEqual(StepSpeed.suggested(for: .walking, maxSpeed: 10), StepSpeed(minimum: 4, maximum: 5))
    }

    /// Obiettivo "Tempo": nessuna fascia, annuncio senza zona, mai "accelera".
    func testFreeTarget() throws {
        let run = WorkoutStep(kind: .work, activity: .running, length: .time(seconds: 180), target: .free,
                              speed: StepSpeed(minimum: 7, maximum: 8))
        let walk = WorkoutStep(kind: .recovery, activity: .walking, length: .time(seconds: 60), target: .free)
        let workout = CustomWorkout(name: "Corsa e cammino", blocks: [WorkoutBlock(repeats: 8, steps: [run, walk])])
        let steps = workout.plannedSteps(for: profile)
        // Limite di sicurezza 171: rallenta sopra 166 (171 − 5), intervallo interno 156–163.
        XCTAssertEqual(IntensityTarget.freeCeiling(for: profile), 166)
        XCTAssertEqual(steps[0].target, 156...163)
        XCTAssertFalse(steps[0].allowsSpeedUp)
        XCTAssertEqual(steps[0].targetText, "Senza fascia")
        XCTAssertEqual(steps[0].announcement, "Ripetuta 1 di 8: corri 3 minuti.")
        XCTAssertEqual(steps[1].announcement, "Recupero: cammina 1 minuto.")
        XCTAssertFalse(run.isLimitedBySafety(for: profile))
        XCTAssertEqual(IntensityTarget.free.sanitized, .free)

        // Il coach: niente "sei in zona" né "accelera"; sopra 166 "rallenta".
        var engine = CoachEngine(configuration: CoachConfiguration(activity: .running, target: 120...140, safetyLimit: profile.safetyLimit))
        let start = Date(timeIntervalSinceReferenceDate: 0)
        engine.beginStep(steps[0], at: start)
        var advice: [CoachAdvice] = []
        for second in stride(from: 0, through: 900, by: 5) {
            let bpm: Double = second < 400 ? 120 : (second < 700 ? 150 : 170)
            if let cue = engine.process(heartRate: bpm, at: start.addingTimeInterval(TimeInterval(second))) {
                advice.append(cue.advice)
            }
        }
        XCTAssertFalse(advice.contains(.keep))
        XCTAssertFalse(advice.contains(.speedUp))
        XCTAssertTrue(advice.contains(.slowDown))
        XCTAssertEqual(engine.status, .above)

        var settings = AppSettings()
        settings.customWorkouts = [workout]
        XCTAssertEqual(try AppSettings.decoded(from: settings.encoded()), settings)
    }

    func testStepSpeedReachesPlanAndSurvivesSaving() throws {
        let run = WorkoutStep(kind: .work, activity: .running, length: .time(seconds: 120), target: .zone(3),
                              speed: StepSpeed(minimum: 6.5, maximum: 8))
        let walk = WorkoutStep(kind: .recovery, activity: .walking, length: .time(seconds: 60), target: .zone(1),
                               speed: StepSpeed(minimum: 4, maximum: 5))
        let workout = CustomWorkout(name: "Corsa e camminata", blocks: [WorkoutBlock(repeats: 2, steps: [run, walk])])
        let steps = workout.plannedSteps(for: profile)
        XCTAssertEqual(steps.map(\.speed), [run.speed, walk.speed, run.speed, walk.speed])
        // La fase nuova copia anche la velocità.
        XCTAssertEqual(WorkoutStep.newStep(after: run).speed, run.speed)

        var settings = AppSettings()
        settings.customWorkouts = [workout]
        XCTAssertEqual(try AppSettings.decoded(from: settings.encoded()), settings)
        // Le fasi salvate dalle versioni precedenti non hanno "speed".
        let oldStep = try JSONEncoder().encode(WorkoutStep(kind: .work, activity: .running, length: .time(seconds: 60), target: .zone(2)))
        XCTAssertFalse(String(decoding: oldStep, as: UTF8.self).contains("speed"))
        XCTAssertNil(try JSONDecoder().decode(WorkoutStep.self, from: oldStep).speed)
    }
}
