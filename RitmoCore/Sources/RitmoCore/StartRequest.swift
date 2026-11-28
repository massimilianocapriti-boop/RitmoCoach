import Foundation

/// Richiesta dell'iPhone di avviare un allenamento sul Watch.
///
/// L'iPhone apre l'app sul Watch con HealthKit, che però trasmette solo il tipo di
/// attività (corsa o camminata). L'allenamento preciso viaggia a parte, con
/// WatchConnectivity, e può arrivare un attimo prima o un attimo dopo.
public struct StartRequest: Codable, Equatable, Sendable {
    /// Chiave usata nell'application context e nei messaggi di WatchConnectivity.
    public static let contextKey = "start"
    /// Oltre questo tempo la richiesta è vecchia e viene ignorata.
    public static let validity: TimeInterval = 120
    /// Tolleranza per gli orologi di iPhone e Watch non perfettamente allineati.
    public static let clockTolerance: TimeInterval = 30

    /// Allenamento pronto oppure personalizzato. Quello personalizzato viaggia per
    /// intero, così il Watch non dipende dall'arrivo delle impostazioni aggiornate.
    public let workout: WorkoutChoice
    public let requestedAt: Date

    public init(workout: WorkoutChoice, requestedAt: Date = Date()) {
        self.workout = workout
        self.requestedAt = requestedAt
    }

    public func isFresh(at date: Date = Date()) -> Bool {
        let age = date.timeIntervalSince(requestedAt)
        return age >= -Self.clockTolerance && age <= Self.validity
    }

    public func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }

    public static func decoded(from data: Data) throws -> StartRequest {
        try JSONDecoder().decode(StartRequest.self, from: data)
    }
}
