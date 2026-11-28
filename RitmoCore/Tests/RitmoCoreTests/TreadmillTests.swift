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

    /// Un tapis roulant finto che usa la tabella `trueTable`.
    private func treadmillReply(trueTable: Int, to bytes: [UInt8]) -> [UInt8] {
        let reply: String
        switch KingsmithCipher.decrypt(bytes, table: trueTable) {
        case "shake": reply = "shake 00"
        case "get_dn": reply = "get_dn KS-NACH-X21C-1751"
        case "get_pk": reply = "get_pk a1b2c3"
        case KingsmithCommand.subscribe: reply = "props CurrentSpeed 0 runState 0 ControlMode 2"
        default: reply = "format error"
        }
        return KingsmithCipher.encrypt(reply, table: trueTable)
    }

    func testDetectsEveryTable() {
        for trueTable in KingsmithCipher.tables.indices {
            var detector = KingsmithTableDetector()
            for command in KingsmithCommand.safeHandshake {
                XCTAssertTrue(detector.isUnambiguous(command), command)
                _ = detector.decode(treadmillReply(trueTable: trueTable, to: KingsmithCipher.encrypt(command, table: 0)))
                XCTAssertTrue(detector.candidates.contains(trueTable), "tabella \(trueTable) scartata")
            }
            for table in detector.candidates where detector.confirmed == nil {
                let reply = treadmillReply(trueTable: trueTable, to: KingsmithCipher.encrypt(KingsmithCommand.subscribe, table: table))
                if detector.probe(sentWith: table, reply: reply) { break }
            }
            XCTAssertEqual(detector.confirmed, trueTable)
        }
    }

    func testUnreadablePacketKeepsCandidates() {
        var detector = KingsmithTableDetector()
        XCTAssertNil(detector.decode(Array("%%%%".utf8)))
        XCTAssertEqual(detector.candidates.count, KingsmithCipher.tables.count)
        // Nessuna risposta alla prova: non cambia niente.
        XCTAssertFalse(detector.probe(sentWith: 2, reply: nil))
        XCTAssertEqual(detector.candidates.count, KingsmithCipher.tables.count)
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

    private func step(_ kind: StepKind, _ target: ClosedRange<Double>) -> PlannedStep {
        PlannedStep(number: 1, label: kind.title, kind: kind, activity: .running, length: .time(seconds: 180), target: target, intensity: .zone(2))
    }

    func testSlowsDownWhenAboveTarget() {
        var c = controller()
        // 160 è 12 bpm sopra 148: passo grande.
        XCTAssertEqual(c.adjust(for: coach(160), currentSpeed: 8, at: at(0)), SpeedChange(speed: 7.5, reason: .slower))
        XCTAssertNil(c.adjust(for: coach(160), currentSpeed: 7.5, at: at(30)))
        XCTAssertEqual(c.adjust(for: coach(152), currentSpeed: 7.5, at: at(45)), SpeedChange(speed: 7.2, reason: .slower))
    }

    func testSpeedsUpWithinMaximum() {
        var c = controller()
        XCTAssertEqual(c.adjust(for: coach(120), currentSpeed: 6, at: at(0)), SpeedChange(speed: 6.3, reason: .faster))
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

    func testManualChangePausesForTwoMinutes() {
        var c = controller()
        XCTAssertEqual(c.adjust(for: coach(160), currentSpeed: 8, at: at(0))?.speed, 7.5)
        c.observe(speed: 7.9, at: at(10)) // il nastro sta ancora rallentando
        c.observe(speed: 7.5, at: at(20))
        XCTAssertFalse(c.isPausedByUser(at: at(20)))
        c.observe(speed: 8.5, at: at(60)) // tasto o telecomando
        XCTAssertTrue(c.isPausedByUser(at: at(179)))
        XCTAssertNil(c.adjust(for: coach(160), currentSpeed: 8.5, at: at(100)))
        XCTAssertEqual(c.adjust(for: coach(160), currentSpeed: 8.5, at: at(181)), SpeedChange(speed: 8, reason: .slower))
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
