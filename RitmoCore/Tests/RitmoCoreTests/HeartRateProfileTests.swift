import XCTest
@testable import RitmoCore

final class HeartRateProfileTests: XCTestCase {
    func testKarvonenZones() {
        let profile = HeartRateProfile(age: 40, restingHeartRate: 60)
        XCTAssertEqual(profile.maxHeartRate, 180)
        XCTAssertEqual(profile.heartRateReserve, 120)
        XCTAssertEqual(profile.zones[1].range, 132...144)
        XCTAssertEqual(profile.zone(for: 140), 2)
        XCTAssertEqual(profile.zone(for: 100), 0)
        XCTAssertEqual(profile.zone(for: 200), 5)
        XCTAssertEqual(profile.safetyLimit, 171)
    }

    func testMeasuredMaxOverridesEstimate() {
        let profile = HeartRateProfile(age: 40, restingHeartRate: 60, measuredMaxHeartRate: 190)
        XCTAssertEqual(profile.maxHeartRate, 190)
    }

    func testEasyRunUsesZoneTwo() {
        let profile = HeartRateProfile(age: 40, restingHeartRate: 60)
        let configuration = WorkoutGoal.easyRun.configuration(for: profile, preferences: CoachPreferences(warmUpMinutes: 3))
        XCTAssertEqual(configuration.target, 132...144)
        XCTAssertEqual(configuration.warmUp, 180)
        XCTAssertEqual(configuration.mode, .steady)
    }

    func testGoalNeverExceedsSafetyLimit() {
        let profile = HeartRateProfile(age: 40, restingHeartRate: 60, safetyLimitOverride: 150)
        let configuration = WorkoutGoal.tempoRun.configuration(for: profile)
        XCTAssertLessThan(configuration.target.upperBound, 150)
        XCTAssertLessThan(configuration.target.lowerBound, configuration.target.upperBound)
    }

    func testSettingsRoundTrip() throws {
        var settings = AppSettings()
        settings.profile.age = 52
        settings.preferences.voiceEnabled = false
        let decoded = try AppSettings.decoded(from: settings.encoded())
        XCTAssertEqual(decoded, settings)
    }

    func testFormatting() {
        XCTAssertEqual(RitmoFormat.duration(65), "01:05")
        XCTAssertEqual(RitmoFormat.duration(3725), "1:02:05")
        XCTAssertEqual(RitmoFormat.pace(metersPerSecond: 1000.0 / 300), "5'00\"")
        XCTAssertEqual(RitmoFormat.pace(metersPerSecond: nil), "--'--\"")
    }
}
