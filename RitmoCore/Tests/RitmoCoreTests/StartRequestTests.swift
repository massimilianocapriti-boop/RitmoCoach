import XCTest
@testable import RitmoCore

final class StartRequestTests: XCTestCase {
    func testRoundTrip() throws {
        let request = StartRequest(goal: .tempoRun, requestedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let decoded = try StartRequest.decoded(from: request.encoded())
        XCTAssertEqual(decoded, request)
    }

    func testFreshness() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let request = StartRequest(goal: .easyRun, requestedAt: now)
        XCTAssertTrue(request.isFresh(at: now))
        XCTAssertTrue(request.isFresh(at: now.addingTimeInterval(119)))
        XCTAssertFalse(request.isFresh(at: now.addingTimeInterval(121)))
        // Orologio del Watch un po' indietro rispetto all'iPhone
        XCTAssertTrue(request.isFresh(at: now.addingTimeInterval(-10)))
        XCTAssertFalse(request.isFresh(at: now.addingTimeInterval(-60)))
    }

    func testDefaultGoalMatchesActivity() {
        XCTAssertEqual(WorkoutGoal.defaultGoal(for: .running), .easyRun)
        XCTAssertEqual(WorkoutGoal.defaultGoal(for: .walking), .briskWalk)
        for activity in [ActivityKind.running, .walking] {
            XCTAssertEqual(WorkoutGoal.defaultGoal(for: activity).activity, activity)
        }
    }
}
