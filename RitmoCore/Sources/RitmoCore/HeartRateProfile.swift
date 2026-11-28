import Foundation

/// Dati fisiologici dell'utente, usati per calcolare le zone cardiache
/// con il metodo della riserva cardiaca (Karvonen).
public struct HeartRateProfile: Codable, Equatable, Sendable {
    /// Età in anni.
    public var age: Int
    /// Frequenza cardiaca a riposo (bpm), idealmente misurata al mattino.
    public var restingHeartRate: Int
    /// FC massima misurata (es. test da sforzo). Se `nil` viene stimata dall'età.
    public var measuredMaxHeartRate: Int?
    /// Limite di sicurezza personale (es. indicato dal medico).
    /// Se `nil` vale il 95% della FC massima.
    public var safetyLimitOverride: Int?

    public init(
        age: Int = 40,
        restingHeartRate: Int = 60,
        measuredMaxHeartRate: Int? = nil,
        safetyLimitOverride: Int? = nil
    ) {
        self.age = age
        self.restingHeartRate = restingHeartRate
        self.measuredMaxHeartRate = measuredMaxHeartRate
        self.safetyLimitOverride = safetyLimitOverride
    }

    /// FC massima: quella misurata se presente, altrimenti formula di Tanaka (208 − 0,7 × età).
    public var maxHeartRate: Int {
        measuredMaxHeartRate ?? Int((208 - 0.7 * Double(age)).rounded())
    }

    /// Riserva cardiaca: differenza tra FC massima e FC a riposo.
    public var heartRateReserve: Int {
        max(maxHeartRate - restingHeartRate, 1)
    }

    /// Soglia oltre la quale il coach chiede di fermarsi e camminare.
    public var safetyLimit: Double {
        Double(safetyLimitOverride ?? Int((0.95 * Double(maxHeartRate)).rounded()))
    }

    /// Battiti corrispondenti a una frazione della riserva cardiaca (0 = riposo, 1 = massimo).
    public func heartRate(atReserve fraction: Double) -> Double {
        Double(restingHeartRate) + fraction * Double(heartRateReserve)
    }

    /// Intervallo di battiti (arrotondato) corrispondente a un intervallo di riserva cardiaca.
    public func heartRateRange(forReserve fractions: ClosedRange<Double>) -> ClosedRange<Double> {
        heartRate(atReserve: fractions.lowerBound).rounded()...heartRate(atReserve: fractions.upperBound).rounded()
    }

    /// Intervallo di battiti di una zona (1–5).
    public func heartRateRange(forZone number: Int) -> ClosedRange<Double> {
        let definitions = HeartRateZone.definitions
        let index = min(max(number, 1), definitions.count) - 1
        return heartRateRange(forReserve: definitions[index].reserve)
    }

    /// Adatta un obiettivo al profilo: il limite alto resta almeno 5 bpm sotto il
    /// limite di sicurezza e l'intervallo è largo almeno 6 bpm.
    public func safeTarget(_ ideal: ClosedRange<Double>) -> ClosedRange<Double> {
        let upper = min(ideal.upperBound, safetyLimit - 5)
        let lower = min(ideal.lowerBound, upper - 6)
        return lower...upper
    }

    /// Le 5 zone cardiache classiche, in battiti.
    public var zones: [HeartRateZone] {
        HeartRateZone.definitions.map { definition in
            HeartRateZone(
                number: definition.number,
                name: definition.name,
                range: heartRateRange(forReserve: definition.reserve)
            )
        }
    }

    /// Zona (1–5) per una frequenza cardiaca; 0 se sotto la zona 1.
    public func zone(for heartRate: Double) -> Int {
        let fraction = (heartRate - Double(restingHeartRate)) / Double(heartRateReserve)
        return HeartRateZone.definitions.last(where: { fraction >= $0.reserve.lowerBound })?.number ?? 0
    }
}

public struct HeartRateZone: Identifiable, Equatable, Sendable {
    public let number: Int
    public let name: String
    public let range: ClosedRange<Double>
    public var id: Int { number }

    static let definitions: [(number: Int, name: String, reserve: ClosedRange<Double>)] = [
        (1, "Recupero", 0.50...0.60),
        (2, "Aerobica leggera", 0.60...0.70),
        (3, "Aerobica media", 0.70...0.80),
        (4, "Soglia", 0.80...0.90),
        (5, "Massimale", 0.90...1.00),
    ]
}
