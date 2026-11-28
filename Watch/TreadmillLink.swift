import CoreBluetooth
import Foundation
import Observation
import RitmoCore

/// Collegamento Bluetooth con un tapis roulant Kingsmith (es. X21).
///
/// Il Watch si collega direttamente, senza iPhone: il tapis roulant accetta una sola app
/// alla volta, quindi KS Fit deve essere chiusa. Il collegamento non avvia e non ferma mai
/// il nastro: legge i dati e, se richiesto, cambia la velocità mentre il nastro gira in
/// modalità manuale.
@MainActor
@Observable
final class TreadmillLink: NSObject {
    enum Status: Equatable {
        case idle
        case searching
        case connecting
        case handshake
        case ready
        case notFound
        case bluetoothOff
        case unauthorized
        case disconnected
    }

    private(set) var status: Status = .idle
    private(set) var reading = TreadmillReading()
    private(set) var deviceName: String?
    /// La tabella di cifratura è verificata dai dati: si possono mandare comandi di velocità.
    private(set) var canControl = false
    private(set) var distance = DistanceAccumulator()
    /// Ultimi eventi del collegamento, per capire dove si ferma (pagina Diagnostica).
    private(set) var log: [String] = []
    /// Messaggi ricevuti / letti come dati.
    private(set) var packetsReceived = 0
    private(set) var dataMessages = 0

    /// Chiamato a ogni nuovo dato del tapis roulant.
    @ObservationIgnored var onReading: (@MainActor (TreadmillReading) -> Void)?

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var writeCharacteristic: CBCharacteristic?
    @ObservationIgnored private var buffer = KingsmithPacketBuffer()
    @ObservationIgnored private var detector = KingsmithTableDetector()
    @ObservationIgnored private var wantsConnection = false
    @ObservationIgnored private var searchTimeout: Task<Void, Never>?
    @ObservationIgnored private var sessionTask: Task<Void, Never>?
    @ObservationIgnored private var lastPacket: [UInt8]?
    @ObservationIgnored private var lastDataDate: Date?
    @ObservationIgnored private var undecodedLogged = 0
    @ObservationIgnored private var lastReplyLogged: String?
    @ObservationIgnored private var loggedPropsKinds = Set<String>()
    @ObservationIgnored private let startDate = Date()

    /// Nastro in movimento, in modalità manuale e cifratura verificata.
    var canSetSpeed: Bool {
        status == .ready && canControl && reading.isRunning && reading.isManualMode
    }

    var statusText: String {
        switch status {
        case .idle: return "Tapis roulant"
        case .searching: return "Cerco il tapis roulant…"
        case .connecting: return "Mi collego…"
        case .handshake: return "Preparo il collegamento…"
        case .ready:
            if dataMessages == 0 { return "Collegato, aspetto i dati…" }
            if !canControl { return "Tapis roulant: solo lettura" }
            if reading.controlMode == 0 { return "Tapis roulant in automatico" }
            return "Tapis roulant collegato"
        case .notFound: return "Tapis roulant non trovato"
        case .bluetoothOff: return "Bluetooth spento"
        case .unauthorized: return "Bluetooth non autorizzato"
        case .disconnected: return "Tapis roulant scollegato"
        }
    }

    /// Riassunto del riconoscimento della cifratura, per la diagnostica.
    var cipherSummary: String {
        let candidates = detector.candidates.map { "\($0 + 1)" }.joined(separator: ",")
        let verified = detector.verified.map { "\($0 + 1)" } ?? "nessuna"
        return "Tabelle possibili: \(candidates) · verificata: \(verified)"
    }

    // MARK: - Comandi

    func connect() {
        wantsConnection = true
        reading = TreadmillReading()
        distance = DistanceAccumulator()
        canControl = false
        detector = KingsmithTableDetector()
        buffer = KingsmithPacketBuffer()
        packetsReceived = 0
        dataMessages = 0
        undecodedLogged = 0
        lastReplyLogged = nil
        loggedPropsKinds = []
        lastDataDate = nil
        log = []
        record("Avvio collegamento")
        if let central {
            if central.state == .poweredOn { startSearch() }
        } else {
            // La prima volta watchOS chiede il permesso per il Bluetooth.
            central = CBCentralManager(delegate: self, queue: nil)
        }
    }

    func disconnect() {
        wantsConnection = false
        searchTimeout?.cancel()
        sessionTask?.cancel()
        central?.stopScan()
        if let peripheral {
            central?.cancelPeripheralConnection(peripheral)
        }
        peripheral = nil
        writeCharacteristic = nil
        canControl = false
        status = .idle
    }

    /// Chiede una nuova velocità. Restituisce `false` se in questo momento non si può.
    @discardableResult
    func setSpeed(_ kmh: Double, note: String? = nil) -> Bool {
        guard canSetSpeed, let table = detector.verified else { return false }
        let command = KingsmithCommand.setSpeed(kmh)
        record("→ \(command) (tab. \(table + 1))" + (note.map { " · \($0)" } ?? ""))
        lastReplyLogged = nil  // la risposta al comando si vede sempre
        Task { await self.write(command, table: table) }
        return true
    }

    // MARK: - Diagnostica

    /// Riga aggiunta da fuori, per esempio dalla velocità automatica.
    func note(_ line: String) {
        record(line)
    }

    private func record(_ line: String) {
        let seconds = Int(Date().timeIntervalSince(startDate)) % 10_000
        log.append("\(seconds)s \(line)")
        // Tiene sempre le prime righe (il collegamento) e le più recenti.
        if log.count > Self.logLimit { log.remove(at: Self.logKeptHead) }
    }

    private static let logLimit = 150
    private static let logKeptHead = 40

    private static func describe(_ reading: TreadmillReading) -> String {
        let speed = reading.speed.map { RitmoFormat.speed($0) } ?? "?"
        let state = reading.runState.map { "\($0)" } ?? "?"
        let mode = reading.controlMode.map { "\($0)" } ?? "?"
        return "velocità \(speed), stato \(state), modalità \(mode)"
    }

    private static func short(_ text: String, _ length: Int = 70) -> String {
        text.count > length ? String(text.prefix(length)) + "…" : text
    }

    // MARK: - Ricerca e collegamento

    private func startSearch() {
        guard wantsConnection, let central, central.state == .poweredOn else { return }
        status = .searching
        record("Cerco dispositivi KS-…")
        central.scanForPeripherals(withServices: nil, options: nil)
        searchTimeout?.cancel()
        searchTimeout = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard let self, !Task.isCancelled, self.status == .searching else { return }
            self.central?.stopScan()
            self.status = .notFound
            self.record("Nessun tapis roulant trovato in 20 s")
        }
    }

    fileprivate func centralChanged(_ state: CBManagerState) {
        switch state {
        case .poweredOn:
            record("Bluetooth acceso")
            if wantsConnection && peripheral == nil && status != .searching { startSearch() }
        case .poweredOff:
            status = .bluetoothOff
            record("Bluetooth spento")
        case .unauthorized:
            status = .unauthorized
            record("Bluetooth non autorizzato")
        default:
            break
        }
    }

    fileprivate func discovered(_ peripheral: CBPeripheral, name: String) {
        guard wantsConnection, status == .searching, KingsmithBluetooth.isTreadmillName(name) else { return }
        searchTimeout?.cancel()
        central?.stopScan()
        self.peripheral = peripheral
        peripheral.delegate = self
        deviceName = name
        status = .connecting
        record("Trovato \(name), mi collego")
        central?.connect(peripheral, options: nil)
    }

    fileprivate func connected(_ peripheral: CBPeripheral) {
        guard peripheral == self.peripheral else { return }
        record("Collegato, cerco i servizi")
        peripheral.discoverServices(nil)
    }

    fileprivate func connectionLost(_ peripheral: CBPeripheral, error: String?) {
        guard peripheral == self.peripheral else { return }
        sessionTask?.cancel()
        writeCharacteristic = nil
        buffer = KingsmithPacketBuffer()
        record("Collegamento perso" + (error.map { ": \($0)" } ?? ""))
        guard wantsConnection else { return }
        status = .disconnected
        // Si ricollega appena il tapis roulant torna raggiungibile.
        central?.connect(peripheral, options: nil)
    }

    fileprivate func servicesFound(_ peripheral: CBPeripheral) {
        let services = peripheral.services ?? []
        record("Servizi: " + services.map(\.uuid.uuidString).joined(separator: ", "))
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    fileprivate func characteristicsFound(_ peripheral: CBPeripheral, service: CBService) {
        let characteristics = service.characteristics ?? []
        record("\(service.uuid.uuidString): " + characteristics.map { characteristic in
            "\(characteristic.uuid.uuidString)[\(Self.describe(characteristic.properties))]"
        }.joined(separator: " "))
        guard writeCharacteristic == nil else { return }
        guard let write = characteristics.first(where: { KingsmithBluetooth.isWriteCharacteristic($0.uuid.uuidString) }),
              let notify = characteristics.first(where: { KingsmithBluetooth.isNotifyCharacteristic($0.uuid.uuidString) })
        else { return }
        writeCharacteristic = write
        record("Uso \(write.uuid.uuidString) per scrivere e \(notify.uuid.uuidString) per ricevere")
        peripheral.setNotifyValue(true, for: notify)
    }

    private static func describe(_ properties: CBCharacteristicProperties) -> String {
        var parts: [String] = []
        if properties.contains(.read) { parts.append("r") }
        if properties.contains(.write) { parts.append("w") }
        if properties.contains(.writeWithoutResponse) { parts.append("wn") }
        if properties.contains(.notify) { parts.append("n") }
        if properties.contains(.indicate) { parts.append("i") }
        return parts.joined(separator: ",")
    }

    fileprivate func notificationsChanged(_ characteristic: CBCharacteristic, error: String?) {
        if let error {
            record("Notifiche non attivate: \(error)")
            return
        }
        guard characteristic.isNotifying, status == .connecting || status == .disconnected else { return }
        record("Notifiche attive")
        sessionTask?.cancel()
        sessionTask = Task { @MainActor [weak self] in
            await self?.runSession()
        }
    }

    // MARK: - Messaggi

    fileprivate func received(_ data: Data) {
        for packet in buffer.append([UInt8](data)) {
            lastPacket = packet
            packetsReceived += 1
            handle(packet)
        }
    }

    private func handle(_ packet: [UInt8]) {
        let wasVerified = detector.verified
        let text = detector.decode(packet)
        canControl = detector.verified != nil
        if let verified = detector.verified, verified != wasVerified {
            record("Tabella \(verified + 1) verificata dai dati")
        } else if wasVerified != nil && detector.verified == nil {
            record("Tabella non più valida: rifaccio il riconoscimento")
        }
        guard let text else {
            if undecodedLogged < 8 {
                undecodedLogged += 1
                let raw = String(decoding: packet, as: UTF8.self)
                record("← \(packet.count) byte non letti: \(Self.short(raw, 40)) · \(cipherSummary)")
            }
            return
        }
        let isData = text.hasPrefix("props") && KingsmithTableDetector.dataQuality(text) > 0
        if text.hasPrefix("props"), !isData {
            // "props" senza dati (es. "props Max 12.0 unit 0" o "props record …", che il
            // X21C manda ogni 36 s): ogni tipo una volta sola, per non riempire il registro.
            let kind = text.split(separator: " ").prefix(2).joined(separator: " ")
            if loggedPropsKinds.insert(kind).inserted { record("← \(Self.short(text))") }
        } else if !isData {
            // Risposte ai comandi: una volta sola se si ripetono uguali.
            if text != lastReplyLogged { record("← \(Self.short(text))") }
            lastReplyLogged = text
        } else if dataMessages < 3 {
            record("← \(Self.short(text))")
        }
        guard text.hasPrefix("props") else { return }
        dataMessages += 1
        lastDataDate = Date()
        let previous = reading
        reading.apply(props: text)
        if dataMessages > 3, reading.speed != previous.speed || reading.runState != previous.runState
            || reading.controlMode != previous.controlMode {
            record("← " + Self.describe(reading))
        }
        if let counter = reading.distance {
            distance.add(counter: counter)
        }
        onReading?(reading)
    }

    /// Avvio come quello dell'app ufficiale, poi richiesta dei dati ripetuta finché arrivano
    /// (e di nuovo se smettono di arrivare). Finché la tabella non è verificata, la richiesta
    /// si manda con una tabella possibile alla volta: quelle sbagliate ricevono "format error".
    private func runSession() async {
        status = .handshake
        for command in KingsmithCommand.safeHandshake {
            record("→ \(command.isEmpty ? "(vuoto)" : command)")
            _ = await request(command, table: 0)
            if Task.isCancelled { return }
        }
        status = .ready
        record(cipherSummary)

        var round = 0
        var initialized = Set<Int>()
        while !Task.isCancelled {
            let silent = lastDataDate.map { Date().timeIntervalSince($0) > 3 } ?? true
            if silent {
                let candidates = detector.candidates
                let table = detector.verified ?? (candidates.isEmpty ? 0 : candidates[round % candidates.count])
                if !initialized.contains(table) {
                    initialized.insert(table)
                    for command in KingsmithCommand.remainingHandshake().dropLast() {
                        record("→ \(command) (tab. \(table + 1))")
                        _ = await request(command, table: table)
                        if Task.isCancelled { return }
                    }
                }
                if round < 30 || round % 10 == 0 {
                    record("→ richiesta dati (tab. \(table + 1))")
                }
                _ = await request(KingsmithCommand.subscribe, table: table, timeout: 1)
                round += 1
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    /// Manda un comando e aspetta la risposta (o la fine del tempo).
    private func request(_ text: String, table: Int, timeout: TimeInterval = 0.5) async -> [UInt8]? {
        let before = packetsReceived
        await write(text, table: table)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if packetsReceived > before { return lastPacket }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    private func write(_ text: String, table: Int) async {
        guard let peripheral, let characteristic = writeCharacteristic else { return }
        let withoutResponse = characteristic.properties.contains(.writeWithoutResponse)
        for frame in KingsmithCipher.frames(text, table: table) {
            if withoutResponse {
                // Aspetta che il Bluetooth sia pronto, per non perdere pezzi.
                var waited = 0
                while !peripheral.canSendWriteWithoutResponse && waited < 50 {
                    try? await Task.sleep(for: .milliseconds(20))
                    waited += 1
                }
            }
            peripheral.writeValue(frame, for: characteristic, type: withoutResponse ? .withoutResponse : .withResponse)
        }
    }

    fileprivate func writeFailed(_ error: String) {
        record("Scrittura non riuscita: \(error)")
    }
}

// MARK: - CBCentralManagerDelegate

// CoreBluetooth chiama questi metodi sulla coda principale (queue: nil).
extension TreadmillLink: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated {
            self.centralChanged(state)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        MainActor.assumeIsolated {
            self.discovered(peripheral, name: name)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            self.connected(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let message = error?.localizedDescription
        MainActor.assumeIsolated {
            self.connectionLost(peripheral, error: message)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let message = error?.localizedDescription
        MainActor.assumeIsolated {
            self.connectionLost(peripheral, error: message)
        }
    }
}

// MARK: - CBPeripheralDelegate

extension TreadmillLink: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            self.servicesFound(peripheral)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            self.characteristicsFound(peripheral, service: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let message = error?.localizedDescription
        MainActor.assumeIsolated {
            self.notificationsChanged(characteristic, error: message)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        MainActor.assumeIsolated {
            self.received(data)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let message = error?.localizedDescription else { return }
        MainActor.assumeIsolated {
            self.writeFailed(message)
        }
    }
}
