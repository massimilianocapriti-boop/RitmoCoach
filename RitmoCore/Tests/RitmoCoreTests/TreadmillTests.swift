import XCTest
@testable import RitmoCore

final class KingsmithProtocolTests: XCTestCase {
    // Valori di riferimento calcolati a parte (Python) con le stesse tabelle.

    func testEncryptKnownValues() {
        XCTAssertEqual(KingsmithCipher.encrypt("shake", table: 0), Array("DAEEOAU=".utf8))
        XCTAssertEqual(KingsmithCipher.encrypt("props CurrentSpeed 6.5", table: 0), Array("DHJvDHhg92/XDm/udFNM6W/kIwYuN9==".utf8))
        XCTAssertEqual(KingsmithCipher.encrypt(KingsmithCommand.subscribe, table: 3), Array("DA/Xdm/XDXan6cR+DmKMIw4ghiZ2Iw4XIwIzIwI1Iwhx".utf8))
        XCTAssertEqual(KingsmithCipher.encrypt("format error", table: 5), Array("6mKXbWF1IG/XDmKX".utf8))
    }

    func testRoundTripWithEveryTable() {
        for table in KingsmithCipher.tables.indices {
            for text in ["", "shake", KingsmithCommand.subscribe, "props CurrentSpeed 12", "time_posix 1795000000"] {
                XCTAssertEqual(KingsmithCipher.decrypt(KingsmithCipher.encrypt(text, table: table), table: table), text)
            }
        }
        // Senza "=" finale si legge lo stesso.
        XCTAssertEqual(KingsmithCipher.decrypt(Array("DAEEOAU".utf8), table: 0), "shake")
    }

    func testFramesAreChunkedAndTerminated() {
        let frames = KingsmithCipher.frames(KingsmithCommand.subscribe, table: 3)
        XCTAssertEqual(frames.map(\.count), [16, 16, 13])
        XCTAssertEqual(frames.last?.last, 0x0D)
        XCTAssertEqual(KingsmithCipher.frames("", table: 0), [Data([0x0D])])
    }

    func testPacketBufferJoinsPieces() {
        var buffer = KingsmithPacketBuffer()
        XCTAssertEqual(buffer.append(Array("DAE".utf8)), [])
        XCTAssertEqual(buffer.append(Array("EOAU=\r6mK".utf8)), [Array("DAEEOAU=".utf8)])
        XCTAssertEqual(buffer.append(Array("XbWF1IG/XDmKX\r".utf8)), [Array("6mKXbWF1IG/XDmKX".utf8)])
    }

    func testVerifiesTableOnlyFromData() {
        for trueTable in KingsmithCipher.tables.indices {
            var detector = KingsmithTableDetector()
            for reply in ["format error", "shake 00", "get_dn KS-NACH-X21C-1751", "get_pk a1b2c3"] {
                _ = detector.decode(KingsmithCipher.encrypt(reply, table: trueTable))
                XCTAssertTrue(detector.candidates.contains(trueTable), "tabella \(trueTable) scartata")
            }
            // Senza dati del nastro nessuna tabella è verificata, anche se ne resta una sola.
            XCTAssertNil(detector.verified, "tabella \(trueTable) verificata senza dati")

            var lastText: String?
            var lastMessage = ""
            for i in 1...10 where detector.verified == nil {
                lastMessage = "props CurrentSpeed \(2 + i % 7).\(i % 10) runState 1 ControlMode 1 RunningDistance \(i * 37) RunningSteps \(i * 52) spm \(100 + i * 7) RunningTotalTime \(i * 3)"
                lastText = detector.decode(KingsmithCipher.encrypt(lastMessage, table: trueTable))
            }
            XCTAssertEqual(detector.verified, trueTable)
            XCTAssertEqual(lastText, lastMessage)
            XCTAssertEqual(detector.best, trueTable)
        }
    }

    /// Pacchetti veri del KS-NACH-X21C (diagnostica della build 13): le risposte hanno "\r"
    /// dentro il testo cifrato. Già la risposta a "shake" lascia solo la tabella 5.
    func testRealX21CReplies() {
        XCTAssertEqual(KingsmithCipher.decrypt(Array("6mKXbWF1IG/XDmKXw9==".utf8), table: 4), "format error")
        XCTAssertEqual(KingsmithCipher.decrypt(Array("DAEEOAUghwiN".utf8), table: 4), "shake 00")
        XCTAssertEqual(KingsmithCipher.decrypt(Array("6A/1cARuIwhN".utf8), table: 4), "get_dn 3")
        XCTAssertEqual(KingsmithCipher.decrypt(Array("bm/1IH/uDHJvdg1=".utf8), table: 4), "net unprov")
        XCTAssertEqual(KingsmithCipher.decrypt(Array("dm/XDAlvbZiMhwi1w9==".utf8), table: 4), "version 0004")

        var detector = KingsmithTableDetector()
        XCTAssertEqual(detector.decode(Array("6mKXbWF1IG/XDmKXw9==".utf8)), "format error")
        XCTAssertEqual(detector.candidates, [0, 1, 2, 4])
        XCTAssertEqual(detector.decode(Array("DAEEOAUghwiN".utf8)), "shake 00")
        XCTAssertEqual(detector.candidates, [4])
        // Una sola tabella rimasta non basta: serve un messaggio di dati.
        XCTAssertNil(detector.verified)
        _ = detector.decode(KingsmithCipher.encrypt("props netled 0 ControlMode 1 runState 1 CurrentSpeed 4.5", table: 4))
        XCTAssertEqual(detector.verified, 4)
    }

    func testUnreadablePacketKeepsCandidates() {
        var detector = KingsmithTableDetector()
        XCTAssertNil(detector.decode(Array("%%%%".utf8)))
        XCTAssertEqual(detector.candidates.count, KingsmithCipher.tables.count)
        XCTAssertNil(detector.verified)
        XCTAssertEqual(detector.best, 0)
    }

    func testDataQuality() {
        XCTAssertEqual(KingsmithTableDetector.dataQuality("props CurrentSpeed 6.5 runState 1 mcu_version V12"), 2)
        XCTAssertEqual(KingsmithTableDetector.dataQuality("props CurrXntSpeed 6.5"), 0)
        XCTAssertEqual(KingsmithTableDetector.dataQuality("shake 00"), 0)
    }

    func testCommands() {
        XCTAssertEqual(KingsmithCommand.setSpeed(6.5), "props CurrentSpeed 6.5")
        XCTAssertEqual(KingsmithCommand.setSpeed(6), "props CurrentSpeed 6")
        XCTAssertEqual(KingsmithCommand.setSpeed(6.04), "props CurrentSpeed 6")
        XCTAssertEqual(KingsmithCommand.setSpeed(12), "props CurrentSpeed 12")
        let rest = KingsmithCommand.remainingHandshake(now: Date(timeIntervalSince1970: 1_795_000_000))
        XCTAssertEqual(rest, ["net", "time_posix 1795000000", "version", KingsmithCommand.subscribe])
    }

    func testBluetoothNames() {
        XCTAssertTrue(KingsmithBluetooth.isTreadmillName("KS-NACH-X21C"))
        XCTAssertTrue(KingsmithBluetooth.isTreadmillName("ks-hdsy-x21c"))
        XCTAssertFalse(KingsmithBluetooth.isTreadmillName("Apple Watch di Massimiliano"))
        for uuid in ["FED7", "fed7", "0002FED7", "0001FED7-0000-1000-8000-00805F9B34FB"] {
            XCTAssertTrue(KingsmithBluetooth.isWriteCharacteristic(uuid), uuid)
        }
        XCTAssertFalse(KingsmithBluetooth.isWriteCharacteristic("FED8"))
        XCTAssertTrue(KingsmithBluetooth.isNotifyCharacteristic("0002FED8"))
        XCTAssertFalse(KingsmithBluetooth.isNotifyCharacteristic("1234"))
    }

    func testReadingFromProps() {
        var reading = TreadmillReading()
        reading.apply(props: "props CurrentSpeed 6.5 runState 1 ControlMode 1 RunningDistance 1230 RunningSteps 1500 spm 120")
        XCTAssertEqual(reading.speed, 6.5)
        XCTAssertTrue(reading.isRunning)
        XCTAssertTrue(reading.isManualMode)
        XCTAssertEqual(reading.distance, 1230)
        XCTAssertEqual(reading.steps, 1500)
        XCTAssertEqual(reading.cadence, 120)

        reading.apply(props: "props mcu_version V1.2 CurrentSpeed 7")
        XCTAssertEqual(reading.speed, 7)
        reading.apply(props: "props Error ErrorCode -5000")
        reading.apply(props: "shake 00")
        XCTAssertEqual(reading.speed, 7)

        reading.apply(props: "props runState 0 ControlMode 0")
        XCTAssertFalse(reading.isRunning)
        XCTAssertFalse(reading.isManualMode)
    }

    func testDistanceAccumulator() {
        var distance = DistanceAccumulator()
        XCTAssertFalse(distance.hasData)
        distance.add(counter: 1000) // il contatore non parte da zero
        XCTAssertEqual(distance.total, 0)
        distance.add(counter: 1010)
        distance.add(counter: 1500)
        XCTAssertEqual(distance.total, 500)
        distance.add(counter: 20) // il tapis roulant ha azzerato il contatore
        XCTAssertEqual(distance.total, 520)
        XCTAssertTrue(distance.hasData)
    }
}

final class TreadmillSpeedControllerTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 0)

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func controller() -> TreadmillSpeedController {
        TreadmillSpeedController(preferences: TreadmillPreferences(autoSpeed: true, maxSpeed: 10, safeSpeed: 3.5))
    }

    /// Obiettivo 130–145, tolleranza ±3 (quindi si interviene sotto 127 e sopra 148), limite 185.
    private func coach(
        _ bpm: Double,
        trend: Double = 0,
        mode: CoachMode = .steady,
        speedUp: Bool = true,
        slowDown: Bool = true
    ) -> CoachSnapshot {
        CoachSnapshot(
            heartRate: bpm,
            trend: trend,
            target: 130...145,
            safetyLimit: 185,
            mode: mode,
            speedUpAllowed: speedUp,
            slowDownAllowed: slowDown
        )
    }

    private func step(_ kind: StepKind, _ target: ClosedRange<Double>, speed: StepSpeed? = nil) -> PlannedStep {
        PlannedStep(number: 1, label: kind.title, kind: kind, activity: .running, length: .time(seconds: 180), target: target, intensity: .zone(2), speed: speed)
    }

    /// Ripetute corsa e camminata con le velocità scelte: si parte dalla massima e si resta
    /// tra minima e massima.
    func testStepWithChosenSpeed() {
        var c = controller()
        let walk = step(.recovery, 120...132, speed: StepSpeed(minimum: 4, maximum: 5))
        let run = step(.work, 130...145, speed: StepSpeed(minimum: 6.5, maximum: 8))
        // Inizio della corsa: parte dalla massima.
        XCTAssertEqual(c.beginStep(run, after: walk, currentSpeed: 5, at: at(0)), SpeedChange(speed: 8, reason: .newStep))
        // Battito alto: scende ogni 45 s, mai sotto la minima.
        XCTAssertEqual(c.adjust(for: coach(160), currentSpeed: 8, at: at(45)), SpeedChange(speed: 7.5, reason: .slower))
        XCTAssertEqual(c.adjust(for: coach(160), currentSpeed: 7.5, at: at(90)), SpeedChange(speed: 7, reason: .slower))
        XCTAssertEqual(c.adjust(for: coach(160), currentSpeed: 6.7, at: at(135)), SpeedChange(speed: 6.5, reason: .slower))
        XCTAssertNil(c.adjust(for: coach(160), currentSpeed: 6.5, at: at(180)))
        // Battito basso: risale, mai sopra la massima.
        XCTAssertEqual(c.adjust(for: coach(110), currentSpeed: 7.8, at: at(225)), SpeedChange(speed: 8, reason: .faster))
        XCTAssertNil(c.adjust(for: coach(110), currentSpeed: 8, at: at(270)))
        // Tasti durante la corsa: pausa.
        c.observe(speed: 9, at: at(300))
        XCTAssertTrue(c.isPausedByUser(at: at(301)))
        // La camminata parte dalla sua velocità anche durante la pausa: è un cambio previsto.
        XCTAssertEqual(c.beginStep(walk, after: run, currentSpeed: 9, at: at(310)), SpeedChange(speed: 5, reason: .newStep))
        XCTAssertFalse(c.isPausedByUser(at: at(311)))
        // Anche nel recupero torna alla velocità scelta (5), mai oltre, e se il battito è
        // alto scende fino a 4.
        XCTAssertEqual(c.adjust(for: coach(110, speedUp: false), currentSpeed: 4.5, at: at(400)), SpeedChange(speed: 5, reason: .faster))
        XCTAssertEqual(c.adjust(for: coach(150), currentSpeed: 5, at: at(445)), SpeedChange(speed: 4.5, reason: .slower))
        XCTAssertEqual(c.adjust(for: coach(150), currentSpeed: 4.5, at: at(490)), SpeedChange(speed: 4, reason: .slower))
        XCTAssertNil(c.adjust(for: coach(150), currentSpeed: 4, at: at(535)))
    }

    /// Obiettivo "Tempo" (corsa 3 minuti a 8 km/h): conta solo il limite vicino a quello di
    /// sicurezza. Limite 185 → rallenta sopra 180, torna alla velocità scelta sotto 167.
    func testFreeStepOnlyNearSafetyLimit() {
        var c = controller()
        let profile = HeartRateProfile(age: 40, restingHeartRate: 60, safetyLimitOverride: 185)
        let free = PlannedStep(
            number: 2, label: "Lavoro", kind: .work, activity: .running, length: .time(seconds: 180),
            target: profile.safeTarget(IntensityTarget.free.idealRange(for: profile)), intensity: .free,
            speed: StepSpeed(minimum: 6, maximum: 8)
        )
        XCTAssertEqual(free.target, 170...177)
        XCTAssertFalse(free.allowsSpeedUp)
        func snapshot(_ bpm: Double, settling: Bool = false) -> CoachSnapshot {
            CoachSnapshot(heartRate: bpm, trend: 0, target: free.target, safetyLimit: 185, mode: .steady,
                          speedUpAllowed: false, slowDownAllowed: !settling)
        }
        XCTAssertEqual(c.beginStep(free, after: nil, currentSpeed: 5, at: at(0)), SpeedChange(speed: 8, reason: .newStep))
        // 165 o 179: nessun cambio.
        XCTAssertNil(c.adjust(for: snapshot(165), currentSpeed: 8, at: at(45)))
        XCTAssertNil(c.adjust(for: snapshot(179), currentSpeed: 8, at: at(50)))
        // Sopra 180: −0,5 ogni 45 s.
        XCTAssertEqual(c.adjust(for: snapshot(182), currentSpeed: 8, at: at(60)), SpeedChange(speed: 7.5, reason: .slower))
        XCTAssertNil(c.adjust(for: snapshot(182), currentSpeed: 7.5, at: at(90)))
        XCTAssertEqual(c.adjust(for: snapshot(182), currentSpeed: 7.5, at: at(105)), SpeedChange(speed: 7, reason: .slower))
        // Sceso sotto 167: torna verso 8, 0,5 alla volta.
        XCTAssertNil(c.adjust(for: snapshot(170), currentSpeed: 7, at: at(150)))
        XCTAssertEqual(c.adjust(for: snapshot(160), currentSpeed: 7, at: at(155)), SpeedChange(speed: 7.5, reason: .faster))
        XCTAssertEqual(c.adjust(for: snapshot(160), currentSpeed: 7.5, at: at(200)), SpeedChange(speed: 8, reason: .faster))
        XCTAssertNil(c.adjust(for: snapshot(160), currentSpeed: 8, at: at(245)))
        // Al limite di sicurezza resta la regola di sempre: subito alla velocità di sicurezza.
        XCTAssertEqual(c.adjust(for: snapshot(186), currentSpeed: 8, at: at(250)), SpeedChange(speed: 3.5, reason: .safety))
        // Senza velocità scelta, dopo una fase "Tempo" non si stima nulla dagli obiettivi.
        let zoneStep = step(.work, 130...145)
        var fresh = controller()
        XCTAssertNil(fresh.beginStep(zoneStep, after: free, currentSpeed: 8, at: at(0)))
    }

    func testStepSpeedWaitsForMovingBelt() {
        var c = controller()
        let run = step(.work, 130...145, speed: StepSpeed(minimum: 7, maximum: 12))
        // Nastro fermo: nessun comando, la velocità resta in sospeso (12 limitata a 10, la
        // massima del Profilo).
        XCTAssertNil(c.beginStep(run, after: nil, currentSpeed: 0, at: at(0)))
        XCTAssertEqual(c.pendingStepSpeed, 10)
        XCTAssertEqual(c.stepRange, 7...10)
        // Battito oltre il limite con il nastro appena partito: prima la sicurezza.
        XCTAssertNil(c.adjust(for: coach(190), currentSpeed: 1, at: at(10)))
        XCTAssertEqual(c.pendingStepSpeed, 10)
        // Il nastro gira e il battito è normale: va alla velocità della fase.
        XCTAssertEqual(c.adjust(for: coach(100), currentSpeed: 1, at: at(20)), SpeedChange(speed: 10, reason: .newStep))
        XCTAssertNil(c.pendingStepSpeed)
        // Limite di sicurezza: scende a 3,5 anche sotto la minima della fase.
        XCTAssertEqual(c.adjust(for: coach(190), currentSpeed: 10, at: at(30)), SpeedChange(speed: 3.5, reason: .safety))
        // Una fase senza velocità scelta toglie i limiti.
        XCTAssertNil(c.beginStep(step(.work, 130...145), after: run, currentSpeed: 3.5, at: at(60)))
        XCTAssertNil(c.stepRange)
    }

    /// Cambio di fase camminata → corsa: un solo comando fino alla velocità nuova, non passi
    /// di 0,5. Il nastro ci mette di più per un salto grande: non è un cambio con i tasti.
    func testWalkRunChangeIsOneJump() {
        var c = controller()
        let walk = step(.recovery, 120...132, speed: StepSpeed(minimum: 3.5, maximum: 3.5))
        let run = step(.work, 130...145, speed: StepSpeed(minimum: 9, maximum: 9.5))
        XCTAssertEqual(c.beginStep(run, after: walk, currentSpeed: 3.5, at: at(0)), SpeedChange(speed: 9.5, reason: .newStep))
        // 6 km/h in più: dopo 20 e 40 s il nastro sta ancora accelerando.
        c.observe(speed: 6, at: at(20))
        c.observe(speed: 8.8, at: at(40))
        XCTAssertFalse(c.isPausedByUser(at: at(40)))
        c.observe(speed: 9.5, at: at(50))
        XCTAssertFalse(c.isPausedByUser(at: at(50)))
        // Ritorno alla camminata, sempre in un colpo.
        XCTAssertEqual(c.beginStep(walk, after: run, currentSpeed: 9.5, at: at(180)), SpeedChange(speed: 3.5, reason: .newStep))
        // Arrivato; poi i tasti: pausa come sempre.
        c.observe(speed: 3.5, at: at(230))
        XCTAssertFalse(c.isPausedByUser(at: at(230)))
        c.observe(speed: 5, at: at(240))
        XCTAssertTrue(c.isPausedByUser(at: at(241)))
    }

    /// Fasi "Tempo" senza velocità scelta: dalla seconda ripetuta tornano subito alla
    /// velocità usata nella fase uguale, anche con un salto grande o dopo i tasti.
    func testFreeStepsWithoutChosenSpeedRememberTheirSpeed() {
        var c = controller()
        let run = PlannedStep(number: 2, label: "Ripetuta", kind: .work, activity: .running,
                              length: .time(seconds: 180), target: 156...163, intensity: .free)
        let walk = PlannedStep(number: 3, label: "Recupero", kind: .recovery, activity: .walking,
                               length: .time(seconds: 60), target: 156...163, intensity: .free)
        // Prima ripetuta: niente da ricordare, l'utente sceglie con i tasti.
        XCTAssertNil(c.beginStep(run, after: nil, currentSpeed: 4, at: at(0)))
        XCTAssertNil(c.beginStep(walk, after: run, currentSpeed: 9, at: at(180)))
        // Seconda ripetuta: da 4 a 9 in un colpo (+5, oltre il limite delle stime).
        XCTAssertEqual(c.beginStep(run, after: walk, currentSpeed: 4, at: at(240)), SpeedChange(speed: 9, reason: .newStep))
        // L'utente alza a 9,5 con i tasti: pausa.
        c.observe(speed: 9.5, at: at(300))
        XCTAssertTrue(c.isPausedByUser(at: at(301)))
        // Il recupero torna comunque alla sua velocità, e la pausa finisce.
        XCTAssertTrue(c.isPausedByUser(at: at(340)))
        XCTAssertEqual(c.beginStep(walk, after: run, currentSpeed: 9.5, at: at(340)), SpeedChange(speed: 4, reason: .newStep))
        XCTAssertFalse(c.isPausedByUser(at: at(341)))
        // La ripetuta dopo riprende i 9,5 scelti con i tasti.
        XCTAssertEqual(c.beginStep(run, after: walk, currentSpeed: 4, at: at(400)), SpeedChange(speed: 9.5, reason: .newStep))
    }

    func testSlowsDownWhenAboveTarget() {
        var c = controller()
        // Sempre 0,5 km/h, vicino o lontano dall'obiettivo.
        XCTAssertEqual(c.adjust(for: coach(160), currentSpeed: 8, at: at(0)), SpeedChange(speed: 7.5, reason: .slower))
        XCTAssertNil(c.adjust(for: coach(160), currentSpeed: 7.5, at: at(30)))
        XCTAssertEqual(c.adjust(for: coach(152), currentSpeed: 7.5, at: at(45)), SpeedChange(speed: 7, reason: .slower))
    }

    func testSpeedsUpWithinMaximum() {
        var c = controller()
        XCTAssertEqual(c.adjust(for: coach(120), currentSpeed: 6, at: at(0)), SpeedChange(speed: 6.5, reason: .faster))
        XCTAssertEqual(c.adjust(for: coach(110), currentSpeed: 9.8, at: at(45)), SpeedChange(speed: 10, reason: .faster))
        XCTAssertNil(c.adjust(for: coach(110), currentSpeed: 10, at: at(90)))
    }

    func testFollowsCoachRules() {
        var c = controller()
        XCTAssertNil(c.adjust(for: coach(120, speedUp: false), currentSpeed: 6, at: at(0)))
        XCTAssertNil(c.adjust(for: coach(120, trend: 5), currentSpeed: 6, at: at(0)))
        XCTAssertNil(c.adjust(for: coach(160, trend: -5), currentSpeed: 6, at: at(0)))
        XCTAssertNil(c.adjust(for: coach(160, slowDown: false), currentSpeed: 6, at: at(0)))
        XCTAssertNil(c.adjust(for: coach(138), currentSpeed: 6, at: at(0)))
        XCTAssertNil(c.adjust(for: coach(147), currentSpeed: 6, at: at(0))) // nella tolleranza
        XCTAssertNil(c.adjust(for: coach(160), currentSpeed: 0, at: at(0))) // nastro fermo
        XCTAssertNil(c.adjust(for: coach(160, mode: .runWalk), currentSpeed: 6, at: at(0)))
    }

    func testSafetyOverridesEverything() {
        var c = controller()
        _ = c.adjust(for: coach(160), currentSpeed: 8, at: at(0))
        c.observe(speed: 9, at: at(20)) // l'utente ha alzato la velocità: pausa
        XCTAssertTrue(c.isPausedByUser(at: at(30)))
        XCTAssertEqual(c.adjust(for: coach(190), currentSpeed: 9, at: at(30)), SpeedChange(speed: 3.5, reason: .safety))
        XCTAssertNil(c.adjust(for: coach(190), currentSpeed: 9, at: at(40)))
        XCTAssertEqual(c.adjust(for: coach(190), currentSpeed: 9, at: at(50)), SpeedChange(speed: 3.5, reason: .safety))
        XCTAssertNil(c.adjust(for: coach(190), currentSpeed: 3.4, at: at(80)))
        XCTAssertEqual(c.adjust(for: coach(190, mode: .runWalk), currentSpeed: 6, at: at(100)), SpeedChange(speed: 3.5, reason: .safety))
    }

    func testManualChangePausesForOneMinute() {
        var c = controller()
        XCTAssertEqual(c.adjust(for: coach(160), currentSpeed: 8, at: at(0))?.speed, 7.5)
        c.observe(speed: 7.9, at: at(10)) // il nastro sta ancora rallentando
        c.observe(speed: 7.5, at: at(20))
        XCTAssertFalse(c.isPausedByUser(at: at(20)))
        c.observe(speed: 8.5, at: at(60)) // tasto o telecomando: pausa di 1 minuto
        XCTAssertTrue(c.isPausedByUser(at: at(119)))
        XCTAssertNil(c.adjust(for: coach(160), currentSpeed: 8.5, at: at(100)))
        XCTAssertFalse(c.isPausedByUser(at: at(121)))
        XCTAssertEqual(c.adjust(for: coach(160), currentSpeed: 8.5, at: at(121)), SpeedChange(speed: 8, reason: .slower))
    }

    func testStepChangesUseMemoryOrEstimate() {
        var c = controller()
        let recovery = step(.recovery, 120...132)
        let work = step(.work, 156...166)
        // Prima ripetuta: nessuna velocità ricordata, stima (161 − 126) × 0,1 = +3,5.
        XCTAssertEqual(c.beginStep(work, after: recovery, currentSpeed: 6, at: at(0)), SpeedChange(speed: 9.5, reason: .newStep))
        XCTAssertNil(c.adjust(for: coach(120), currentSpeed: 9.5, at: at(30))) // aspetta 45 s
        // Recupero: torna alla velocità del recupero precedente.
        XCTAssertEqual(c.beginStep(recovery, after: work, currentSpeed: 9.2, at: at(180)), SpeedChange(speed: 6, reason: .newStep))
        // Seconda ripetuta: torna alla velocità della prima (9,2).
        XCTAssertEqual(c.beginStep(work, after: recovery, currentSpeed: 6.1, at: at(300)), SpeedChange(speed: 9.2, reason: .newStep))
        // Primo passo dell'allenamento: niente da ricordare né da stimare.
        var fresh = controller()
        XCTAssertNil(fresh.beginStep(work, after: nil, currentSpeed: 6, at: at(0)))
        // Recupero senza memoria: stima −3,5, e nel recupero non accelera mai.
        XCTAssertEqual(fresh.beginStep(recovery, after: work, currentSpeed: 10, at: at(10)), SpeedChange(speed: 6.5, reason: .newStep))
        // Nastro sotto il minimo (1 km/h, come nella prova vera): il recupero non lo porta a 2.
        var slow = controller()
        XCTAssertNil(slow.beginStep(recovery, after: work, currentSpeed: 1, at: at(0)))
    }

    func testStepIncreaseIsLimited() {
        var c = controller()
        let easy = step(.recovery, 100...110)
        let hard = step(.work, 160...166)
        // Stima +5,8 km/h, limitata a +4 e poi alla velocità massima (10).
        XCTAssertEqual(c.beginStep(hard, after: easy, currentSpeed: 5, at: at(0))?.speed, 9)
        // Da 7: 7 + 4 = 11, ma la velocità massima scelta è 10.
        XCTAssertEqual(c.beginStep(hard, after: easy, currentSpeed: 7, at: at(100))?.speed, 10)
    }

    func testAnnouncements() {
        XCTAssertEqual(SpeedChange(speed: 8.1, reason: .faster).announcement, "Aumento la velocità a 8,1")
        XCTAssertEqual(SpeedChange(speed: 7, reason: .slower).announcement, "Abbasso la velocità a 7")
        XCTAssertEqual(SpeedChange(speed: 3.5, reason: .safety).announcement, "Battito troppo alto: abbasso la velocità a 3,5")
        XCTAssertEqual(SpeedChange(speed: 9.5, reason: .newStep).announcement, "Velocità 9,5")
        XCTAssertEqual(RitmoFormat.speed(8), "8 km/h")
        XCTAssertEqual(RitmoFormat.speed(12.04), "12 km/h")
    }

    func testCoachSnapshotRules() {
        var configuration = CoachConfiguration(activity: .running, target: 130...145, safetyLimit: 185)
        configuration.warmUp = 300
        var engine = CoachEngine(configuration: configuration)
        XCTAssertNil(engine.snapshot(at: t0))
        engine.process(heartRate: 120, at: t0)
        XCTAssertEqual(engine.snapshot(at: at(10))?.speedUpAllowed, false) // riscaldamento
        XCTAssertEqual(engine.snapshot(at: at(300))?.speedUpAllowed, true)

        let recovery = step(.recovery, 120...132)
        engine.beginStep(recovery, at: at(400))
        XCTAssertEqual(engine.snapshot(at: at(410))?.slowDownAllowed, false) // attesa dopo il cambio fase
        XCTAssertEqual(engine.snapshot(at: at(450))?.slowDownAllowed, true)
        XCTAssertEqual(engine.snapshot(at: at(450))?.speedUpAllowed, false) // recupero
        XCTAssertEqual(engine.snapshot(at: at(450))?.target, 120...132)
    }

    func testTreadmillPreferencesInOldSettings() throws {
        let old = #"{"profile":{"age":52,"restingHeartRate":58},"preferences":{"voiceEnabled":true,"hapticsEnabled":true,"announceHeartRate":true,"warmUpMinutes":5},"customWorkouts":[]}"#
        let decoded = try AppSettings.decoded(from: Data(old.utf8))
        XCTAssertEqual(decoded.treadmill, TreadmillPreferences())
        XCTAssertFalse(decoded.treadmill.autoSpeed)

        var settings = AppSettings()
        settings.treadmill = TreadmillPreferences(autoSpeed: true, maxSpeed: 9.5, safeSpeed: 4)
        XCTAssertEqual(try AppSettings.decoded(from: settings.encoded()), settings)
    }
}
