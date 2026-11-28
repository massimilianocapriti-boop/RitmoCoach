import Foundation

// Protocollo Bluetooth dei tapis roulant Kingsmith / WalkingPad (es. X21 "KS-NACH-X21C").
//
// I comandi sono testi ("props CurrentSpeed 6.5"): si codificano in base64, poi ogni
// carattere viene sostituito con una tabella e si aggiunge "\r". Esistono più tabelle,
// a seconda del firmware: quella giusta si riconosce dalle risposte del tapis roulant.
// Le informazioni sul protocollo vengono dal lavoro della comunità sul progetto open
// source QZ (qdomyos-zwift); questo codice è scritto da zero.

/// Cifratura dei messaggi Kingsmith.
public enum KingsmithCipher {
    static let plain = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=".utf8)

    /// Le tabelle conosciute: ognuna è una permutazione dell'alfabeto base64.
    public static let tables: [[UInt8]] = [
        "SaCw4FGHIJqLhN+P9RVTU/WcY6ObDdefgEijklmnopQrsBuvMxXz1yA2t5078KZ3=",
        "ZaCw4FGHIJqLhN+P9RMTU/WcY6ObDdefgEijklmnopQrsBuvVxXz1yA2t5078KS3=",
        "0aCw4FGHIJqLhN+P9RVTU/WcY6ObDdefgEijklmnopQrsBuvMxXz1yA2t5Z78KS3=",
        "ZaCw4FGHIJqLhN9P+RVTU/WcY6ObDdefgEijklmnopQrsBuvMxXz1yA2t5078KS3=",
        "iaCw4FGHIJqLhN+P9RVTU/WcY6ObDdefgEZjklmnopQrsBuvMxXz1yA2t5078KS3=",
        "ZaCw4FGHIJqLhN+P8RVTU/WcY6ObDdefgEijklmnopQrsBuvMxXz1yA2t5079KS3=",
        "baCw4FGHIJqLhN+P9RVTU/WcY6OZDdefgEijklmnopQrsBuvMxXz1yA2t5078KS3=",
    ].map { Array($0.utf8) }

    /// Fine di ogni messaggio.
    public static let terminator: UInt8 = 0x0D

    /// Testo → base64 → sostituzione con la tabella (senza "\r").
    public static func encrypt(_ text: String, table: Int) -> [UInt8] {
        let base64 = Array(Data(text.utf8).base64EncodedString().utf8)
        let substitution = tables[table]
        return base64.map { byte in
            guard let index = plain.firstIndex(of: byte) else { return byte }
            return substitution[index]
        }
    }

    /// Operazione inversa. `nil` se i byte non vengono da questa tabella o non sono testo.
    public static func decrypt(_ cipher: [UInt8], table: Int) -> String? {
        let substitution = tables[table]
        var base64: [UInt8] = []
        base64.reserveCapacity(cipher.count)
        for byte in cipher {
            guard let index = substitution.firstIndex(of: byte) else { return nil }
            base64.append(plain[index])
        }
        // Tollera i messaggi senza "=" finali.
        while base64.count % 4 != 0 { base64.append(UInt8(ascii: "=")) }
        guard let data = Data(base64Encoded: Data(base64)) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Messaggio pronto da scrivere: cifrato, con "\r" in fondo, a pezzi da 16 byte.
    public static func frames(_ text: String, table: Int, chunkSize: Int = 16) -> [Data] {
        let bytes = encrypt(text, table: table) + [terminator]
        return stride(from: 0, to: bytes.count, by: chunkSize).map { start in
            Data(bytes[start..<min(start + chunkSize, bytes.count)])
        }
    }
}

/// Rimette insieme i messaggi che arrivano a pezzi: ognuno finisce con "\r".
public struct KingsmithPacketBuffer: Sendable {
    private var pending: [UInt8] = []

    public init() {}

    public mutating func append(_ bytes: [UInt8]) -> [[UInt8]] {
        pending += bytes
        var packets: [[UInt8]] = []
        while let end = pending.firstIndex(of: KingsmithCipher.terminator) {
            let packet = Array(pending[..<end])
            pending.removeSubrange(...end)
            if !packet.isEmpty { packets.append(packet) }
        }
        // Protezione da dati senza fine messaggio.
        if pending.count > 2048 { pending.removeAll() }
        return packets
    }
}

/// Capisce quale tabella usa il tapis roulant.
///
/// 1. I primi comandi dell'avvio (`KingsmithCommand.safeHandshake`) hanno la stessa forma
///    con tutte le tabelle: si mandano subito e le risposte scartano le tabelle che
///    producono testo senza senso. La tabella vera non viene mai scartata.
/// 2. Se ne resta più di una, si manda `KingsmithCommand.subscribe` (diverso con ogni
///    tabella) con una tabella alla volta: quella giusta non riceve "format error".
public struct KingsmithTableDetector: Sendable {
    public private(set) var candidates: [Int] = Array(KingsmithCipher.tables.indices)

    public init() {}

    /// Tabella certa: solo con questa si mandano comandi di velocità.
    public var confirmed: Int? {
        candidates.count == 1 ? candidates[0] : nil
    }

    /// Decodifica un messaggio del tapis roulant e restringe le tabelle possibili.
    /// - Returns: il testo, solo se tutte le tabelle rimaste lo leggono allo stesso modo.
    public mutating func decode(_ packet: [UInt8]) -> String? {
        var readings: [(table: Int, text: String)] = []
        for table in candidates {
            if let text = KingsmithCipher.decrypt(packet, table: table), Self.isPlausible(text) {
                readings.append((table, text))
            }
        }
        // Un messaggio che nessuna tabella capisce non deve cancellarle tutte.
        guard let first = readings.first else { return nil }
        candidates = readings.map { $0.table }
        return readings.allSatisfy({ $0.text == first.text }) ? first.text : nil
    }

    /// Esito della prova con una tabella: `true` se la tabella è confermata.
    public mutating func probe(sentWith table: Int, reply: [UInt8]?) -> Bool {
        guard candidates.contains(table), let reply else { return false }
        guard let text = KingsmithCipher.decrypt(reply, table: table),
              Self.isPlausible(text),
              !text.hasPrefix("format") else {
            if candidates.count > 1 { candidates.removeAll { $0 == table } }
            return false
        }
        candidates = [table]
        return true
    }

    /// Il comando ha gli stessi byte con tutte le tabelle rimaste.
    public func isUnambiguous(_ text: String) -> Bool {
        Set(candidates.map { KingsmithCipher.encrypt(text, table: $0) }).count == 1
    }

    /// Testo stampabile che inizia con una parola (es. "props", "shake", "format error").
    static func isPlausible(_ text: String) -> Bool {
        guard !text.isEmpty,
              text.unicodeScalars.allSatisfy({ (32..<127).contains($0.value) }) else { return false }
        let firstWord = text.split(separator: " ", maxSplits: 1).first ?? ""
        return !firstWord.isEmpty && firstWord.unicodeScalars.allSatisfy {
            CharacterSet.letters.contains($0) || $0 == "_"
        }
    }
}

/// I comandi da mandare al tapis roulant.
public enum KingsmithCommand {
    /// Primi comandi dell'avvio: hanno la stessa forma con tutte le tabelle.
    public static let safeHandshake = ["", "shake", "get_dn", "get_pk"]
    /// Chiede al tapis roulant di mandare velocità, stato, distanza…
    public static let subscribe = "servers getProp 1 2 7 12 23 24 31"

    /// Resto dell'avvio, dopo aver riconosciuto la tabella.
    public static func remainingHandshake(now: Date = Date()) -> [String] {
        ["net", "time_posix \(Int(now.timeIntervalSince1970))", "version", subscribe]
    }

    /// "props CurrentSpeed 6.5" (km/h, una cifra decimale; "6" se intera).
    public static func setSpeed(_ kmh: Double) -> String {
        let tenths = Int((kmh * 10).rounded())
        let text = tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
        return "props CurrentSpeed \(text)"
    }
}

/// Nomi e caratteristiche Bluetooth dei tapis roulant Kingsmith.
public enum KingsmithBluetooth {
    private static let baseSuffix = "-0000-1000-8000-00805F9B34FB"

    /// I tapis roulant Kingsmith si presentano con nomi tipo "KS-NACH-X21C".
    public static func isTreadmillName(_ name: String) -> Bool {
        name.uppercased().hasPrefix("KS-")
    }

    /// Forma lunga di un UUID: "FED7" → "0000FED7-0000-1000-8000-00805F9B34FB".
    public static func normalized(_ uuid: String) -> String {
        let upper = uuid.uppercased()
        switch upper.count {
        case 4: return "0000" + upper + baseSuffix
        case 8: return upper + baseSuffix
        default: return upper
        }
    }

    /// Caratteristica su cui si scrive: …FED7 (0000FED7, 0001FED7 o 0002FED7).
    public static func isWriteCharacteristic(_ uuid: String) -> Bool {
        normalized(uuid).hasSuffix("FED7" + baseSuffix)
    }

    /// Caratteristica da cui arrivano i messaggi: …FED8.
    public static func isNotifyCharacteristic(_ uuid: String) -> Bool {
        normalized(uuid).hasSuffix("FED8" + baseSuffix)
    }
}

/// Ultimi valori comunicati dal tapis roulant.
public struct TreadmillReading: Equatable, Sendable {
    /// km/h.
    public var speed: Double?
    /// 1 = nastro in movimento, 0 = fermo.
    public var runState: Int?
    /// 0 = automatica, 1 = manuale, 2 = attesa.
    public var controlMode: Int?
    /// Contatore del tapis roulant, in metri.
    public var distance: Double?
    public var steps: Int?
    /// Passi al minuto.
    public var cadence: Double?

    public init() {}

    public var isRunning: Bool { runState == 1 && (speed ?? 0) > 0 }
    /// La velocità si può cambiare dall'app solo in modalità manuale.
    public var isManualMode: Bool { controlMode == 1 }

    /// Aggiorna i valori da un messaggio "props Chiave Valore Chiave Valore…".
    public mutating func apply(props text: String) {
        let tokens = text.split(separator: " ").map(String.init)
        guard tokens.first == "props" else { return }
        var index = 1
        while index + 1 < tokens.count {
            let key = tokens[index]
            if key == "Error" { break }
            if let value = Double(tokens[index + 1]) {
                switch key {
                case "CurrentSpeed": speed = value
                case "runState": runState = Int(value)
                case "ControlMode": controlMode = Int(value)
                case "RunningDistance": distance = value
                case "RunningSteps": steps = Int(value)
                case "spm": cadence = value
                default: break
                }
            }
            index += 2
        }
    }
}

/// Distanza percorsa durante l'allenamento a partire dal contatore del tapis roulant,
/// che non parte da zero e si azzera quando il nastro si ferma.
public struct DistanceAccumulator: Equatable, Sendable {
    public private(set) var total: Double = 0
    private var lastCounter: Double?

    public init() {}

    public var hasData: Bool { lastCounter != nil }

    public mutating func add(counter: Double) {
        if let lastCounter {
            total += counter >= lastCounter ? counter - lastCounter : counter
        }
        lastCounter = counter
    }
}
