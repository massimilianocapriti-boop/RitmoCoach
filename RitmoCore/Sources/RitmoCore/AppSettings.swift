import Foundation

public struct CoachPreferences: Codable, Equatable, Sendable {
    public var voiceEnabled: Bool
    public var hapticsEnabled: Bool
    public var announceHeartRate: Bool
    public var warmUpMinutes: Int

    public init(
        voiceEnabled: Bool = true,
        hapticsEnabled: Bool = true,
        announceHeartRate: Bool = true,
        warmUpMinutes: Int = 5
    ) {
        self.voiceEnabled = voiceEnabled
        self.hapticsEnabled = hapticsEnabled
        self.announceHeartRate = announceHeartRate
        self.warmUpMinutes = warmUpMinutes
    }
}

/// Impostazioni modificate sull'iPhone e inviate al Watch.
public struct AppSettings: Codable, Equatable, Sendable {
    public var profile: HeartRateProfile
    public var preferences: CoachPreferences
    /// Allenamenti creati dall'utente sull'iPhone.
    public var customWorkouts: [CustomWorkout]
    /// Tapis roulant: velocità automatica e limiti.
    public var treadmill: TreadmillPreferences

    /// Oltre questo numero l'iPhone non ne fa creare altri: il contesto inviato
    /// al Watch ha un limite di dimensione.
    public static let maxCustomWorkouts = 30

    public init(
        profile: HeartRateProfile = HeartRateProfile(),
        preferences: CoachPreferences = CoachPreferences(),
        customWorkouts: [CustomWorkout] = [],
        treadmill: TreadmillPreferences = TreadmillPreferences()
    ) {
        self.profile = profile
        self.preferences = preferences
        self.customWorkouts = customWorkouts
        self.treadmill = treadmill
    }

    private enum CodingKeys: String, CodingKey {
        case profile
        case preferences
        case customWorkouts
        case treadmill
    }

    /// Legge anche le impostazioni salvate dalle versioni precedenti, che non
    /// avevano gli allenamenti personalizzati: profilo e preferenze non si perdono.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        profile = try container.decodeIfPresent(HeartRateProfile.self, forKey: .profile) ?? HeartRateProfile()
        preferences = try container.decodeIfPresent(CoachPreferences.self, forKey: .preferences) ?? CoachPreferences()
        customWorkouts = try container.decodeIfPresent([CustomWorkout].self, forKey: .customWorkouts) ?? []
        treadmill = try container.decodeIfPresent(TreadmillPreferences.self, forKey: .treadmill) ?? TreadmillPreferences()
    }

    public static let storageKey = "ritmocoach.settings"
    /// Chiave usata nell'application context di WatchConnectivity.
    public static let contextKey = "settings"

    public func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }

    public static func decoded(from data: Data) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: data)
    }

    public static func load(from defaults: UserDefaults = .standard) -> AppSettings {
        guard let data = defaults.data(forKey: storageKey),
              let settings = try? decoded(from: data) else { return AppSettings() }
        return settings
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? encoded() else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}

/// Valori letti dai sensori durante l'allenamento (arrivano a pezzi, quindi sono opzionali).
public struct LiveMetrics: Equatable, Sendable {
    public var heartRate: Double?
    public var heartRateDate: Date?
    public var averageHeartRate: Double?
    public var activeEnergy: Double?
    public var distance: Double?
    public var runningSpeed: Double?

    public init() {}
}
