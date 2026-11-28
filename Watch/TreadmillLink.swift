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
    /// La cifratura è riconosciuta con certezza: si possono mandare comandi di velocità.
    private(set) var canControl = false
    private(set) var distance = DistanceAccumulator()

    /// Chiamato a ogni nuovo dato del tapis roulant.
    @ObservationIgnored var onReading: (@MainActor (TreadmillReading) -> Void)?

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var writeCharacteristic: CBCharacteristic?
    @ObservationIgnored private var buffer = KingsmithPacketBuffer()
    @ObservationIgnored private var detector = KingsmithTableDetector()
    @ObservationIgnored private var wantsConnection = false
    @ObservationIgnored private var searchTimeout: Task<Void, Never>?
    @ObservationIgnored private var handshakeTask: Task<Void, Never>?
    @ObservationIgnored private var lastPacket: [UInt8]?
    @ObservationIgnored private var packetCount = 0

    /// Nastro in movimento, in modalità manuale e cifratura certa.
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
            if !canControl { return "Tapis roulant: solo lettura" }
            if reading.controlMode == 0 { return "Tapis roulant in automatico" }
            return "Tapis roulant collegato"
        case .notFound: return "Tapis roulant non trovato"
        case .bluetoothOff: return "Bluetooth spento"
        case .unauthorized: return "Bluetooth non autorizzato"
        case .disconnected: return "Tapis roulant scollegato"
        }
    }

    // MARK: - Comandi

    func connect() {
        wantsConnection = true
        reading = TreadmillReading()
        distance = DistanceAccumulator()
        canControl = false
        detector = KingsmithTableDetector()
        buffer = KingsmithPacketBuffer()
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
        handshakeTask?.cancel()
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
    func setSpeed(_ kmh: Double) -> Bool {
        guard canSetSpeed, let table = detector.confirmed else { return false }
        let command = KingsmithCommand.setSpeed(kmh)
        Task { await self.write(command, table: table) }
        return true
    }

    // MARK: - Ricerca e collegamento

    private func startSearch() {
        guard wantsConnection, let central, central.state == .poweredOn else { return }
        status = .searching
        central.scanForPeripherals(withServices: nil, options: nil)
        searchTimeout?.cancel()
        searchTimeout = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard let self, !Task.isCancelled, self.status == .searching else { return }
            self.central?.stopScan()
            self.status = .notFound
        }
    }

    fileprivate func centralChanged(_ state: CBManagerState) {
        switch state {
        case .poweredOn:
            if wantsConnection && (status == .idle || status == .bluetoothOff) { startSearch() }
        case .poweredOff:
            status = .bluetoothOff
        case .unauthorized:
            status = .unauthorized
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
        central?.connect(peripheral, options: nil)
    }

    fileprivate func connected(_ peripheral: CBPeripheral) {
        guard peripheral == self.peripheral else { return }
        peripheral.discoverServices(nil)
    }

    fileprivate func connectionLost(_ peripheral: CBPeripheral) {
        guard peripheral == self.peripheral else { return }
        handshakeTask?.cancel()
        writeCharacteristic = nil
        buffer = KingsmithPacketBuffer()
        guard wantsConnection else { return }
        status = .disconnected
        // Si ricollega appena il tapis roulant torna raggiungibile.
        central?.connect(peripheral, options: nil)
    }

    fileprivate func servicesFound(_ peripheral: CBPeripheral) {
        for service in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    fileprivate func characteristicsFound(_ peripheral: CBPeripheral, service: CBService) {
        guard writeCharacteristic == nil else { return }
        let characteristics = service.characteristics ?? []
        guard let write = characteristics.first(where: { KingsmithBluetooth.isWriteCharacteristic($0.uuid.uuidString) }),
              let notify = characteristics.first(where: { KingsmithBluetooth.isNotifyCharacteristic($0.uuid.uuidString) })
        else { return }
        writeCharacteristic = write
        peripheral.setNotifyValue(true, for: notify)
    }

    fileprivate func notificationsStarted(_ characteristic: CBCharacteristic) {
        guard characteristic.isNotifying, status == .connecting || status == .disconnected else { return }
        handshakeTask?.cancel()
        handshakeTask = Task { @MainActor [weak self] in
            await self?.runHandshake()
        }
    }

    // MARK: - Messaggi

    fileprivate func received(_ data: Data) {
        for packet in buffer.append([UInt8](data)) {
            lastPacket = packet
            packetCount += 1
            handle(packet)
        }
    }

    private func handle(_ packet: [UInt8]) {
        let text: String?
        if let table = detector.confirmed {
            text = KingsmithCipher.decrypt(packet, table: table)
        } else {
            text = detector.decode(packet)
        }
        guard let text, text.hasPrefix("props") else { return }
        reading.apply(props: text)
        if let counter = reading.distance {
            distance.add(counter: counter)
        }
        onReading?(reading)
    }

    /// Avvio: comandi uguali per tutte le tabelle, riconoscimento della tabella,
    /// resto dell'avvio e richiesta dei dati.
    private func runHandshake() async {
        status = .handshake
        for command in KingsmithCommand.safeHandshake {
            _ = await request(command, table: 0)
            if Task.isCancelled { return }
        }
        if detector.confirmed == nil {
            for table in detector.candidates where detector.confirmed == nil {
                let reply = await request(KingsmithCommand.subscribe, table: table, timeout: 1.5)
                if Task.isCancelled { return }
                if detector.probe(sentWith: table, reply: reply) { break }
            }
        }
        if let table = detector.confirmed {
            for command in KingsmithCommand.remainingHandshake() {
                _ = await request(command, table: table)
                if Task.isCancelled { return }
            }
            canControl = true
        } else {
            // Tabella incerta: si chiedono comunque i dati, ma niente comandi di velocità.
            for table in detector.candidates {
                _ = await request(KingsmithCommand.subscribe, table: table)
                if Task.isCancelled { return }
            }
        }
        status = .ready
    }

    /// Manda un comando e aspetta la risposta (o la fine del tempo).
    private func request(_ text: String, table: Int, timeout: TimeInterval = 0.5) async -> [UInt8]? {
        let before = packetCount
        await write(text, table: table)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if packetCount > before { return lastPacket }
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
        MainActor.assumeIsolated {
            self.connectionLost(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            self.connectionLost(peripheral)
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
        MainActor.assumeIsolated {
            self.notificationsStarted(characteristic)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        MainActor.assumeIsolated {
            self.received(data)
        }
    }
}
