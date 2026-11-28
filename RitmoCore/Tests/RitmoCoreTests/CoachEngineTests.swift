import XCTest
@testable import RitmoCore

final class CoachEngineTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 0)

    private struct Emitted: Equatable {
        let second: TimeInterval
        let advice: CoachAdvice
    }

    private func makeConfiguration(mode: CoachMode = .steady, warmUp: TimeInterval = 0) -> CoachConfiguration {
        var configuration = CoachConfiguration(activity: .running, mode: mode, target: 130...145, safetyLimit: 185)
        configuration.warmUp = warmUp
        return configuration
    }

    /// Simula un campione di battito ogni `step` secondi e raccoglie le indicazioni emesse.
    private func simulate(
        _ engine: inout CoachEngine,
        from start: TimeInterval,
        through end: TimeInterval,
        step: TimeInterval = 5,
        heartRate: (TimeInterval) -> Double
    ) -> [Emitted] {
        var cues: [Emitted] = []
        for second in stride(from: start, through: end, by: step) {
            if let cue = engine.process(heartRate: heartRate(second), at: t0.addingTimeInterval(second)) {
                cues.append(Emitted(second: second, advice: cue.advice))
            }
        }
        return cues
    }

    func testInTargetAnnouncesKeepOnceAfterConfirmation() {
        var engine = CoachEngine(configuration: makeConfiguration())
        let cues = simulate(&engine, from: 0, through: 120) { _ in 138 }
        XCTAssertEqual(cues, [Emitted(second: 10, advice: .keep)])
        XCTAssertEqual(engine.status, .inTarget)
    }

    func testAboveTargetSlowsDownAndRemindsAfterInterval() {
        var engine = CoachEngine(configuration: makeConfiguration())
        let cues = simulate(&engine, from: 0, through: 120) { _ in 160 }
        XCTAssertEqual(cues, [
            Emitted(second: 0, advice: .slowDown),
            Emitted(second: 90, advice: .slowDown),
        ])
    }

    func testNoSpeedUpDuringWarmUp() {
        var engine = CoachEngine(configuration: makeConfiguration(warmUp: 300))
        let cues = simulate(&engine, from: 0, through: 320) { _ in 110 }
        XCTAssertEqual(cues, [Emitted(second: 300, advice: .speedUp)])
    }

    func testFallingHeartRateSuppressesReminder() {
        var engine = CoachEngine(configuration: makeConfiguration())
        // Sopra zona, poi l'utente rallenta e il battito scende di ~9 bpm/min.
        let cues = simulate(&engine, from: 0, through: 150) { t in
            t <= 60 ? 165 : 165 - 0.15 * (t - 60)
        }
        XCTAssertEqual(cues, [Emitted(second: 0, advice: .slowDown)])
        XCTAssertLessThan(engine.trend, -4)
    }

    func testOvershootWaitsForHeartRateToSettle() {
        var engine = CoachEngine(configuration: makeConfiguration())
        let cues = simulate(&engine, from: 0, through: 60) { t in t == 0 ? 160 : 120 }
        XCTAssertEqual(cues, [
            Emitted(second: 0, advice: .slowDown),
            Emitted(second: 45, advice: .speedUp),
        ])
    }

    func testDangerRepeatsStopEveryTwentySeconds() {
        var configuration = makeConfiguration()
        configuration.safetyLimit = 171
        var engine = CoachEngine(configuration: configuration)
        let cues = simulate(&engine, from: 0, through: 45) { _ in 175 }
        XCTAssertEqual(cues.map(\.advice), [.stop, .stop, .stop])
        XCTAssertEqual(cues.map(\.second), [0, 20, 40])
        XCTAssertEqual(engine.status, .danger)
    }

    func testRunWalkCycle() {
        var engine = CoachEngine(configuration: {
            var configuration = CoachConfiguration(activity: .running, mode: .runWalk, target: 130...150, safetyLimit: 185)
            configuration.warmUp = 60
            return configuration
        }())
        XCTAssertEqual(engine.currentActivity, .walking)

        let cues = simulate(&engine, from: 0, through: 165) { t in
            switch t {
            case ..<65: return 110   // riscaldamento camminando
            case ..<125: return 160  // corsa: il battito sale
            default: return 120      // cammino: il battito scende
            }
        }
        XCTAssertEqual(cues, [
            Emitted(second: 60, advice: .switchToRun),
            Emitted(second: 120, advice: .switchToWalk),
            Emitted(second: 165, advice: .switchToRun),
        ])
        XCTAssertEqual(engine.currentActivity, .running)
    }

    func testTimeInTarget() {
        var engine = CoachEngine(configuration: makeConfiguration())
        _ = simulate(&engine, from: 0, through: 200) { t in t <= 100 ? 140 : 160 }
        XCTAssertEqual(engine.timeTracked, 200, accuracy: 0.001)
        XCTAssertEqual(engine.timeInTargetFraction, 0.525, accuracy: 0.001)
    }

    func testIgnoresInvalidAndOutOfOrderSamples() {
        var engine = CoachEngine(configuration: makeConfiguration())
        XCTAssertNil(engine.process(heartRate: 0, at: t0))
        XCTAssertNil(engine.smoothedHeartRate)
        engine.process(heartRate: 140, at: t0.addingTimeInterval(10))
        XCTAssertNil(engine.process(heartRate: 100, at: t0.addingTimeInterval(5)))
        XCTAssertEqual(engine.smoothedHeartRate, 140)
    }

    // MARK: - Fasi degli allenamenti personalizzati

    private func plannedStep(_ kind: StepKind, _ activity: ActivityKind = .running, target: ClosedRange<Double>) -> PlannedStep {
        PlannedStep(
            number: 1,
            label: kind.title,
            kind: kind,
            activity: activity,
            length: .time(seconds: 600),
            target: target,
            intensity: .heartRate(lower: Int(target.lowerBound), upper: Int(target.upperBound))
        )
    }

    func testNewStepChangesTargetAndWaitsBeforeSpeedUp() {
        var engine = CoachEngine(configuration: makeConfiguration())
        var cues = simulate(&engine, from: 0, through: 55) { _ in 138 }
        // A 60 s inizia una ripetuta più veloce: il battito è ancora 138, sotto 150–160.
        engine.beginStep(plannedStep(.work, target: 150...160), at: t0.addingTimeInterval(60))
        XCTAssertEqual(engine.configuration.target, 150...160)
        cues += simulate(&engine, from: 60, through: 150) { _ in 138 }
        XCTAssertEqual(cues, [
            Emitted(second: 10, advice: .keep),
            Emitted(second: 105, advice: .speedUp), // 45 s dopo l'inizio della fase
        ])
    }

    func testKeepIsRepeatedInNewStep() {
        var engine = CoachEngine(configuration: makeConfiguration())
        var cues = simulate(&engine, from: 0, through: 55) { _ in 138 }
        engine.beginStep(plannedStep(.work, target: 132...144), at: t0.addingTimeInterval(60))
        cues += simulate(&engine, from: 60, through: 120) { _ in 138 }
        XCTAssertEqual(cues, [
            Emitted(second: 10, advice: .keep),
            Emitted(second: 70, advice: .keep),
        ])
    }

    func testRecoveryNeverAsksToSpeedUp() {
        var engine = CoachEngine(configuration: makeConfiguration())
        engine.beginStep(plannedStep(.recovery, .walking, target: 120...130), at: t0)
        let cues = simulate(&engine, from: 0, through: 300) { _ in 100 }
        XCTAssertEqual(cues, [])
        XCTAssertEqual(engine.currentActivity, .walking)
        XCTAssertEqual(engine.status, .below)
    }

    func testRecoverySlowsDownAfterSettling() {
        var engine = CoachEngine(configuration: makeConfiguration())
        engine.beginStep(plannedStep(.recovery, .walking, target: 120...130), at: t0)
        let cues = simulate(&engine, from: 0, through: 140) { _ in 150 }
        XCTAssertEqual(cues, [
            Emitted(second: 45, advice: .slowDown),
            Emitted(second: 135, advice: .slowDown),
        ])
        XCTAssertEqual(CoachAdvice.slowDown.message(for: engine.currentActivity), "Rallenta il passo")
    }

    func testDangerIsImmediateEvenWhileSettling() {
        var engine = CoachEngine(configuration: makeConfiguration())
        engine.beginStep(plannedStep(.work, target: 150...160), at: t0)
        let cues = simulate(&engine, from: 0, through: 5) { _ in 190 }
        XCTAssertEqual(cues, [Emitted(second: 0, advice: .stop)])
    }

    func testFinishedPlanStopsAskingToSpeedUp() {
        var engine = CoachEngine(configuration: makeConfiguration())
        engine.beginStep(plannedStep(.work, target: 130...145), at: t0)
        engine.finishPlan()
        let cues = simulate(&engine, from: 0, through: 200) { _ in 100 }
        XCTAssertEqual(cues, [])
    }

    func testMessagesDependOnActivity() {
        XCTAssertEqual(CoachAdvice.speedUp.message(for: .running), "Aumenta il ritmo")
        XCTAssertEqual(CoachAdvice.speedUp.message(for: .walking), "Cammina più veloce")
        let cue = CoachCue(advice: .slowDown, heartRate: 162, date: t0)
        XCTAssertEqual(cue.spokenText(for: .running, includeHeartRate: true), "Rallenta. Battito 162.")
    }
}
