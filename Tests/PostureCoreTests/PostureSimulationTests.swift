import XCTest
@testable import PostureCore

/// End-to-end checks on simulated people: a laptop in front of you, and a laptop beside an
/// external monitor (the camera sees you from the side), at several angles, distances and heights.
final class PostureSimulationTests: XCTestCase {
    static let setups: [(name: String, angle: Double)] = [
        ("laptop in front", 0),
        ("laptop 45° to your right", -45),
        ("laptop 40° to your left", 40),
        ("laptop 30° to your right", -30),
    ]
    static let seeds: [UInt64] = [1, 2, 3]
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Calibration

    func calibrate(angle: Double, seed: UInt64, distance: Double = 0.6, height: Double = 0.12) throws -> PostureBaseline {
        let rec = simulateSession(cameraAngle: angle, seed: seed, height: height, distance: distance)
        return try PostureBaseline.calibrate(rec.frames.filter { $0.label == "calibrate" }.compactMap(\.frame), at: Self.start)
    }

    func testCalibrationTellsFrontFromSide() throws {
        for seed in Self.seeds {
            let front = try calibrate(angle: 0, seed: seed)
            XCTAssertEqual(front.view, .front)
            XCTAssertEqual(front.facing, 0)
            let slightlyOff = try calibrate(angle: 15, seed: seed)
            XCTAssertEqual(slightlyOff.view, .front, "a laptop a little off-centre is still straight on")
            let right = try calibrate(angle: -45, seed: seed)
            XCTAssertEqual(right.view, .angled)
            XCTAssertEqual(right.facing, 1)
            let left = try calibrate(angle: 40, seed: seed)
            XCTAssertEqual(left.view, .angled)
            XCTAssertEqual(left.facing, -1, "camera on the other side: you face the other way in its picture")
        }
    }

    func testCalibrationWarnsAboutPoorCameraPositions() throws {
        XCTAssertEqual(try calibrate(angle: 0, seed: 1).warnings, [])
        XCTAssertFalse(try calibrate(angle: -45, seed: 1).warnings.contains(.steepAngle))
        XCTAssertTrue(try calibrate(angle: -62, seed: 1).warnings.contains(.steepAngle))
        // Very close: the shoulders fall below the picture.
        XCTAssertTrue(try calibrate(angle: 0, seed: 1, distance: 0.4, height: 0.12).warnings.contains(.shouldersNotVisible))
    }

    // MARK: Poses (guided sessions)

    func testEveryPoseIsCaughtInEverySetup() throws {
        for setup in Self.setups {
            for seed in Self.seeds {
                let r = try PostureEvaluation.run(simulateSession(cameraAngle: setup.angle, seed: seed))
                for row in r.rows where row.label != "headForward" {
                    guard let caught = row.caught else { continue }
                    let what = "\(setup.name), seed \(seed), \(row.label)"
                    XCTAssertTrue(caught, "\(what): \(row.confirmed) confirmed")
                    if PostureRecording.expected(for: row.label, view: r.baseline.view)!.isEmpty {
                        XCTAssertGreaterThanOrEqual(row.score, 0.95, "\(what): false alarms in \(Int((1 - row.score) * 100))% of frames")
                    } else {
                        XCTAssertGreaterThanOrEqual(row.score, 0.8, "\(what): caught in only \(Int(row.score * 100))% of frames")
                    }
                }
            }
        }
    }

    /// Pushing your head 10 cm forward is caught from the side. (7 cm is borderline: caught in about
    /// half the runs.) Straight on, it only makes your face bigger, so it counts as leaning in once
    /// that passes the limit: 14 cm from 60 cm.
    func testClearHeadForwardIsCaught() throws {
        for setup in Self.setups {
            for seed in Self.seeds {
                let r = try PostureEvaluation.run(simulateSession(cameraAngle: setup.angle, seed: seed, amount: setup.angle == 0 ? 2 : 1.5))
                let row = try XCTUnwrap(r.rows.first { $0.label == "headForward" })
                XCTAssertEqual(row.caught, true, "\(setup.name), seed \(seed): \(Int(row.score * 100))%")
            }
        }
    }

    func testSideCameraLeavesSidewaysLeansUnscored() throws {
        let r = try PostureEvaluation.run(simulateSession(cameraAngle: -45, seed: 1))
        XCTAssertEqual(r.baseline.view, .angled)
        XCTAssertNil(r.rows.first { $0.label == "leanLeft" }?.caught)
        let front = try PostureEvaluation.run(simulateSession(cameraAngle: 0, seed: 1))
        XCTAssertEqual(front.rows.first { $0.label == "leanLeft" }?.caught, true)
    }

    func testLookingAtTheOtherScreenIsNotBadPosture() throws {
        for setup in Self.setups where setup.angle != 0 {
            for seed in Self.seeds {
                let r = try PostureEvaluation.run(simulateSession(cameraAngle: setup.angle, seed: seed))
                let row = try XCTUnwrap(r.rows.first { $0.label == "otherScreen" })
                XCTAssertGreaterThanOrEqual(Double(row.notComparable) / Double(row.frames), 0.8, "\(setup.name), seed \(seed)")
                XCTAssertEqual(row.confirmed, [], "\(setup.name), seed \(seed)")
            }
        }
    }

    /// Straight on, leaning in shows as your face getting bigger, so it takes a lean in proportion to
    /// how far you sit: 17 cm from 60 cm, 23 cm from 80 cm.
    func testDistanceAndCameraHeightDontMatter() throws {
        for angle in [0.0, -45] {
            for (distance, height) in [(0.45, 0.0), (0.8, 0.0), (0.6, 0.25), (0.75, -0.05)] {
                let amount = angle == 0 ? max(1, distance / 0.6) : 1
                let r = try PostureEvaluation.run(simulateSession(cameraAngle: angle, seed: 4, height: height, distance: distance, amount: amount))
                for row in r.rows where ["good", "slouch", "leanIn", "headDown"].contains(row.label) {
                    XCTAssertEqual(row.caught, true, "camera \(angle)°, \(distance) m away, \(height) m up: \(row.label)")
                }
            }
        }
    }

    // MARK: Live (detector + coach, the way the app runs them)

    struct Live {
        var changes: [NoticeChange] = []
        var confirmed: Set<PostureIssue> = []
        var notComparable = 0
        var frames = 0
    }

    /// Calibrates for 6 s (plus 6 s looking at `alsoCalibrate`, if given), then acts out `plan`
    /// with frames at 2 per second and coach ticks once a second.
    func live(angle: Double, seed: UInt64 = 1, plan: [(pose: String, seconds: Double)], swayScale: Double = 1,
              alsoCalibrate: String? = nil) throws -> Live {
        let cam = Camera(angle: angle)
        var noise = Noise(seed: seed)
        let phase = noise.next() * 6
        var t = 0.0
        func frame(_ pose: String) -> PoseFrame? {
            var b = Body()
            apply(pose, to: &b, cameraAngle: angle)
            sway(&b, t: t, phase: phase, scale: swayScale)
            return pose == "away" ? nil : observePose(b, cam, noise: &noise)
        }
        func collect(_ pose: String) -> [PoseFrame] {
            var out: [PoseFrame] = []
            for _ in 0..<12 { if let f = frame(pose) { out.append(f) }; t += 0.5 }
            return out
        }
        var profile = PostureProfile(setupKey: "sim", name: "Simulated")
        profile.add(try PostureBaseline.calibrate(collect("good"), at: Self.start))
        if let extra = alsoCalibrate {
            profile.add(try PostureBaseline.calibrate(collect(extra), at: Self.start.addingTimeInterval(t)))
        }

        let detector = PostureDetector(baselines: profile.baselines)
        let coach = PostureCoach()
        var run = Live()
        let origin = t
        for step in plan {
            let end = t + step.seconds
            while t < end {
                let reading = detector.add(frame(step.pose), at: Self.start.addingTimeInterval(t))
                run.frames += 1
                if reading.status == .notComparable { run.notComparable += 1 }
                run.confirmed.formUnion(reading.confirmed)
                if t.truncatingRemainder(dividingBy: 1) == 0 {
                    let before = coach.notice
                    coach.tick(now: Self.start.addingTimeInterval(t), input: PostureInput(reading.status))
                    if coach.notice != before { run.changes.append(NoticeChange(t: t - origin, from: before, to: coach.notice)) }
                }
                t += 0.5
            }
        }
        return run
    }

    func testLongStretchesOfGoodPostureNeverNag() throws {
        for setup in Self.setups {
            for seed in Self.seeds {
                // 20 minutes of sitting well, moving about more than in calibration.
                let run = try live(angle: setup.angle, seed: seed, plan: [("good", 20 * 60)], swayScale: 1.5)
                XCTAssertEqual(run.confirmed, [], "\(setup.name), seed \(seed)")
                XCTAssertTrue(run.changes.isEmpty, "\(setup.name), seed \(seed): \(run.changes)")
            }
        }
    }

    func testLookingAcrossAWideMonitorIsNotLeaning() throws {
        // A 4K monitor is wide: reading its edges turns the head 15° either way. Vision's face box
        // changes size as you turn, which once read as leaning in (seen in a real recording).
        for setup in Self.setups {
            for seed in Self.seeds {
                let plan = Array(repeating: [("monitorLeft", 90.0), ("good", 60.0), ("monitorRight", 90.0)], count: 5)
                    .flatMap { $0 }.map { (pose: $0.0, seconds: $0.1) }
                let run = try live(angle: setup.angle, seed: seed, plan: plan)
                XCTAssertEqual(run.confirmed, [], "\(setup.name), seed \(seed)")
                XCTAssertTrue(run.changes.isEmpty, "\(setup.name), seed \(seed): \(run.changes)")
                XCTAssertLessThan(Double(run.notComparable) / Double(run.frames), 0.2,
                                  "\(setup.name), seed \(seed): the edges of the monitor should still be checked")
            }
        }
    }

    func testSlouchingGetsOneNoticeThatClearsWhenYouSitUp() throws {
        for setup in Self.setups {
            let run = try live(angle: setup.angle, plan: [("good", 60), ("slouch", 60), ("good", 60)])
            let shown = run.changes.shown
            XCTAssertEqual(shown.count, 1, "\(setup.name): \(run.changes)")
            guard let first = shown.first else { continue }
            // 10 s to confirm the slouch, then 20 s of it.
            XCTAssertGreaterThanOrEqual(first, 60 + 30, setup.name)
            XCTAssertLessThanOrEqual(first, 60 + 40, setup.name)
            let resolved = try XCTUnwrap(run.changes.first { $0.to == nil }, setup.name)
            XCTAssertGreaterThan(resolved.t, 120, setup.name)
            XCTAssertLessThanOrEqual(resolved.t, 120 + 10, "\(setup.name): the notice should go within seconds of sitting up")
        }
    }

    func testBriefSlipsDontCount() throws {
        for setup in Self.setups {
            // 15 s slouches once a minute for 10 minutes: never 20 s within a minute.
            let plan = Array(repeating: [("slouch", 15.0), ("good", 45.0)], count: 10).flatMap { $0 }
            let run = try live(angle: setup.angle, plan: plan.map { (pose: $0.0, seconds: $0.1) })
            XCTAssertTrue(run.changes.isEmpty, setup.name)
        }
    }

    func testCalibratingTheOtherScreenToo() throws {
        for setup in Self.setups where setup.angle != 0 {
            // Without it, two minutes facing the laptop screen are simply not judged.
            let plain = try live(angle: setup.angle, plan: [("otherScreen", 120)])
            XCTAssertGreaterThan(Double(plain.notComparable) / Double(plain.frames), 0.8, setup.name)
            XCTAssertEqual(plain.confirmed, [])
            // With a second calibration facing it, they are judged, and judged fine.
            let both = try live(angle: setup.angle, plan: [("otherScreen", 120)], alsoCalibrate: "otherScreen")
            XCTAssertLessThan(Double(both.notComparable) / Double(both.frames), 0.1, setup.name)
            XCTAssertEqual(both.confirmed, [], setup.name)
            XCTAssertTrue(both.changes.isEmpty, setup.name)
        }
    }

    func testLeavingTheFrameIsNotBadPosture() throws {
        let run = try live(angle: -45, plan: [("good", 30), ("away", 300), ("good", 30)])
        XCTAssertEqual(run.confirmed, [])
        XCTAssertTrue(run.changes.isEmpty)
    }

    func testTheNoticeDoesntFlipBetweenProblems() throws {
        // A slouch sets off several checks with similar scores. A real work log showed the notice
        // switching between "head forward" and "leaning in" every few seconds.
        for setup in Self.setups {
            for seed in Self.seeds {
                let run = try live(angle: setup.angle, seed: seed, plan: [("good", 30), ("slouch", 120), ("leanIn", 60)])
                let switches = run.changes.filter { $0.from != nil && $0.to != nil }
                XCTAssertLessThanOrEqual(switches.count, 1, "\(setup.name), seed \(seed): \(run.changes)")
            }
        }
    }
}
