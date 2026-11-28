import Foundation

public enum RitmoFormat {
    /// "mm:ss" oppure "h:mm:ss".
    public static func duration(_ interval: TimeInterval) -> String {
        let total = max(Int(interval.rounded(.down)), 0)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return "\(hours):\(twoDigits(minutes)):\(twoDigits(seconds))"
        }
        return "\(twoDigits(minutes)):\(twoDigits(seconds))"
    }

    /// Passo in minuti al km, es. 5'32" (trattini se fermo).
    public static func pace(metersPerSecond speed: Double?) -> String {
        let placeholder = "--'--\""
        guard let speed, speed > 0.5 else { return placeholder }
        let secondsPerKm = Int((1000 / speed).rounded())
        guard secondsPerKm < 3600 else { return placeholder }
        return "\(secondsPerKm / 60)'\(twoDigits(secondsPerKm % 60))\""
    }

    /// Velocità con la virgola e senza ",0": 8 → "8", 8.5 → "8,5".
    public static func speedNumber(_ kmh: Double) -> String {
        let tenths = Int((kmh * 10).rounded())
        return tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10),\(tenths % 10)"
    }

    /// Velocità del tapis roulant, es. "8,5 km/h".
    public static func speed(_ kmh: Double) -> String {
        "\(speedNumber(kmh)) km/h"
    }

    /// Distanza in km con due decimali, es. "2,34 km".
    public static func distance(meters: Double, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let km = meters / 1000
        return (formatter.string(from: NSNumber(value: km)) ?? "\(km)") + " km"
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}
