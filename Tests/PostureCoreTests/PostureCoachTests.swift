import XCTest
@testable import PostureCore

/// A change of the notice: shown (from nil), switched to another problem, or hidden (to nil).
struct NoticeChange: Equatable {
    var t: Double
    var from: PostureIssue?
    var to: PostureIssue?
}

extension Array where Element == NoticeChange {
    var shown: [Double] { filter { $0.from == nil && $0.to != nil }.map(\.t) }
}

/// The notice policy, one simulated second at a time.
final class PostureCoachTests: XCTestCase {
    var coach = PostureCoach()
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var t = 0.0
    var changes: [NoticeChange] = []

    func run(_ seconds: Int, _ input: PostureInput) {
        for _ in 0..<seconds {
            t += 1
            now += 1
            let before = coach.notice
            coach.tick(now: now, input: input)
            if coach.notice != before { changes.append(NoticeChange(t: t, from: before, to: coach.notice)) }
        }
    }

    func testNoticeAfter20SecondsOfBadPosture() {
        run(19, .bad(.slouching))
        XCTAssertTrue(changes.isEmpty)
        run(1, .bad(.slouching))
        XCTAssertEqual(changes, [NoticeChange(t: 20, from: nil, to: .slouching)])
    }

    func testBadTimeNeedNotBeContinuousButMustFallInTheWindow() {
        // 12 s bad, 30 s good, 8 s bad: 20 s within 50 s.
        run(12, .bad(.leaningIn))
        run(30, .good)
        run(8, .bad(.leaningIn))
        XCTAssertEqual(changes.shown, [50])
    }

    func testOldBadTimeFallsOutOfTheWindow() {
        run(15, .bad(.leaningIn))
        run(70, .good)               // window is 60 s
        run(15, .bad(.leaningIn))
        XCTAssertTrue(changes.isEmpty)
    }

    func testSittingUpClearsTheNoticeAndStartsTheCooldown() {
        run(20, .bad(.slouching))
        run(1, .good)
        XCTAssertNotNil(coach.notice, "one good second isn't enough")
        run(1, .good)
        XCTAssertNil(coach.notice)
        // Slouching again right away: quiet for 3 minutes.
        XCTAssertEqual(PostureCoach.cooldown, 3 * 60)
        run(150, .bad(.slouching))
        XCTAssertEqual(changes.shown, [20])
        run(100, .bad(.slouching))
        XCTAssertEqual(changes.shown.count, 2)
        XCTAssertGreaterThanOrEqual(changes.shown[1], 22 + 180)
    }

    func testIgnoredNoticeGoesAwayAfterAWhileAndStaysAway() {
        run(20, .bad(.slouching))
        run(Int(PostureCoach.timeout), .bad(.slouching))
        XCTAssertNil(coach.notice)
        run(150, .bad(.slouching))
        XCTAssertEqual(changes.shown, [20])
    }

    func testSittingUpShowsThatsBetterFor2SecondsThenNothing() {
        XCTAssertEqual(PostureCoach.confirmFor, 2)
        run(20, .bad(.slouching))
        XCTAssertFalse(coach.confirming, "not while the notice shows")
        run(2, .good)                // t = 22: fixed
        XCTAssertNil(coach.notice)
        XCTAssertTrue(coach.confirming)
        run(1, .good)
        XCTAssertTrue(coach.confirming)
        run(1, .good)                // t = 24: 2 s later
        XCTAssertFalse(coach.confirming)
        run(30, .good)
        XCTAssertFalse(coach.confirming)
    }

    func testNoConfirmationWithoutANotice() {
        run(10, .bad(.slouching))
        run(5, .good)
        XCTAssertFalse(coach.confirming)
    }

    func testNoConfirmationWhenTheNoticeTimesOut() {
        run(20, .bad(.slouching))
        run(Int(PostureCoach.timeout), .bad(.slouching))
        XCTAssertNil(coach.notice)
        XCTAssertFalse(coach.confirming)
        run(5, .good)
        XCTAssertFalse(coach.confirming, "sitting up after the notice went isn't confirmed")
    }

    func testNoConfirmationWhenChecksAreHeld() {
        // Not now, Pause, away, a locked screen or a closed lid all reach the coach as .held.
        run(20, .bad(.slouching))
        run(1, .held)
        XCTAssertNil(coach.notice)
        XCTAssertFalse(coach.confirming)
        run(5, .good)
        XCTAssertFalse(coach.confirming)
    }

    func testConfirmationEndsWhenChecksAreHeld() {
        run(20, .bad(.slouching))
        run(2, .good)
        XCTAssertTrue(coach.confirming)
        run(1, .held)
        XCTAssertFalse(coach.confirming)
    }

    func testConfirmationEndsWhenPostureSlipsAgain() {
        run(20, .bad(.slouching))
        run(2, .good)
        XCTAssertTrue(coach.confirming)
        run(1, .bad(.slouching))
        XCTAssertFalse(coach.confirming)
        XCTAssertNil(coach.notice, "the cooldown still holds")
    }

    func testNoticeFollowsTheWorstProblem() {
        run(20, .bad(.slouching))
        run(1, .bad(.headDown))
        XCTAssertEqual(changes, [NoticeChange(t: 20, from: nil, to: .slouching), NoticeChange(t: 21, from: .slouching, to: .headDown)])
    }

    func testHeldChecksHideTheNoticeAndForgetBadTime() {
        run(20, .bad(.slouching))
        run(1, .held)                // checks pause
        XCTAssertNil(coach.notice)
        run(19, .bad(.slouching))
        XCTAssertEqual(changes.shown.count, 1, "bad time from before the hold doesn't count")
        run(50, .held)
        run(10, .bad(.slouching))
        XCTAssertEqual(changes.shown.count, 1)
    }

    func testUnknownNeitherHelpsNorHurts() {
        run(10, .bad(.slouching))
        run(30, .unknown)
        run(10, .bad(.slouching))
        XCTAssertEqual(changes.shown, [50])
    }

    func testStatusMapsToInput() {
        XCTAssertEqual(PostureInput(.good), .good)
        XCTAssertEqual(PostureInput(.bad(.headDown)), .bad(.headDown))
        XCTAssertEqual(PostureInput(.noPerson), .unknown)
        XCTAssertEqual(PostureInput(.notComparable), .unknown)
        XCTAssertEqual(PostureInput(.notCalibrated), .unknown)
    }
}
