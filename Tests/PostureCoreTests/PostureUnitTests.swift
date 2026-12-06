import XCTest
@testable import PostureCore

final class PostureUnitTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// A straight-on frame: face at (cx, cy) of height h, ears and shoulders in place.
    func frame(cx: Double = 0.67, cy: Double = 0.6, h: Double = 0.35, yaw: Double? = 0, pitch: Double? = 0, roll: Double? = 0,
               shoulders: Bool = true, ears: Int = 2, shoulderDrop: Double = 0.45) -> PoseFrame {
        var f = PoseFrame()
        f.face = FaceBox(cx: cx, cy: cy, w: h * 0.85, h: h)
        f.yaw = yaw
        f.pitch = pitch
        f.roll = roll
        f.nose = P2(cx, cy - 0.05 * h)
        f.leftEye = P2(cx + 0.15 * h, cy + 0.1 * h)
        f.rightEye = P2(cx - 0.15 * h, cy + 0.1 * h)
        if ears >= 1 { f.leftEar = P2(cx + 0.35 * h, cy) }
        if ears >= 2 { f.rightEar = P2(cx - 0.35 * h, cy) }
        if shoulders {
            f.leftShoulder = P2(cx + 0.9 * h, cy - shoulderDrop * h * 2)
            f.rightShoulder = P2(cx - 0.9 * h, cy - shoulderDrop * h * 2)
        }
        return f
    }

    func baseline(_ make: () -> PoseFrame = { PoseFrame() }) throws -> PostureBaseline {
        try PostureBaseline.calibrate(Array(repeating: frame(), count: 10), at: t0)
    }

    // MARK: Metrics

    func testFrameWithoutAFaceIsNotMeasured() {
        XCTAssertThrowsError(try PostureMetrics(PoseFrame())) { XCTAssertEqual($0 as? PostureError, .noFace) }
    }

    func testMetricsAverageVisiblePoints() throws {
        let m = try PostureMetrics(frame())
        XCTAssertEqual(m.earCount, 2)
        XCTAssertEqual(m.shoulderCount, 2)
        XCTAssertEqual(m.earY!, 0.6, accuracy: 1e-9)
        XCTAssertEqual(m.shoulderTilt!, 0, accuracy: 1e-9)
        XCTAssertEqual(m.noseOffset!, 0, accuracy: 1e-9, "nose between the ears")
        let one = try PostureMetrics(frame(shoulders: true, ears: 1))
        XCTAssertEqual(one.earCount, 1)
        XCTAssertEqual(one.noseOffset!, -0.35, accuracy: 1e-9, "nose to one side of the only visible ear")
    }

    func testTheTallerPicturesPointsLandWhereThe640x480PictureHasThem() {
        XCTAssertEqual(P2.vision(0.675, 0.3, width: 640, height: 480), P2(0.9, 0.3))
        // The same point in the 1328x1760 picture, centred on the same sensor area and a third taller.
        let p = P2.vision(0.5 + 0.9 - 2.0 / 3, 0.5 + (0.3 - 0.5) * 1328 / 1760, width: 1328, height: 1760)
        XCTAssertEqual(p.x, 0.9, accuracy: 1e-9)
        XCTAssertEqual(p.y, 0.3, accuracy: 1e-9)
        XCTAssertEqual(P2.vision(0.5, 0, width: 1328, height: 1760).y, -0.163, accuracy: 0.001, "below the 640x480 picture")
        XCTAssertEqual(P2.vision(0, 0.5, width: 1328, height: 1760).x, 1.0 / 6, accuracy: 1e-9, "narrower")
        XCTAssertEqual(P2.vision(0.2, 0.7, width: 480, height: 636), P2.vision(0.2, 0.7, width: 1328, height: 1760), "scaled down")
    }

    // MARK: Calibration

    func testOnlyPicturesThatMapIntoTheUnitsAreJudged() {
        for (w, h) in [(640, 480), (1760, 1328), (480, 636), (1328, 1760)] { XCTAssertTrue(P2.canPlace(width: w, height: h), "\(w)x\(h)") }
        for (w, h) in [(1920, 1080), (1280, 720), (1080, 1920), (1552, 1552)] { XCTAssertFalse(P2.canPlace(width: w, height: h), "\(w)x\(h)") }
    }

    func testACalibrationWithoutEarsOrShouldersJudgesFramesThatHaveThem() throws {
        // Calibrated where Vision found only the face (the 640x480 picture, lid open wide).
        let b = try PostureBaseline.calibrate(Array(repeating: frame(shoulders: false, ears: 0), count: 10), at: t0)
        XCTAssertEqual(b.warnings, [.shouldersNotVisible])
        let good = PostureScoring.scores(try PostureMetrics(frame()), vs: b, PostureThresholds())
        XCTAssertTrue(good.values.allSatisfy { abs($0) < 0.1 }, "\(good)")
        let slouch = PostureScoring.scores(try PostureMetrics(frame(cy: 0.45)), vs: b, PostureThresholds())
        XCTAssertGreaterThan(slouch[.slouching] ?? 0, 1)
    }

    func testCalibrationNeedsEnoughFrames() {
        XCTAssertThrowsError(try PostureBaseline.calibrate(Array(repeating: frame(), count: 5) + [PoseFrame(), PoseFrame(), PoseFrame()], at: t0)) {
            XCTAssertEqual($0 as? PostureError, .notEnoughFrames(found: 5, needed: 8))
        }
    }

    func testCalibrationRejectsMovingAround() {
        let frames = (0..<10).map { frame(cy: 0.5 + Double($0) * 0.03) }
        XCTAssertThrowsError(try PostureBaseline.calibrate(frames, at: t0)) { XCTAssertEqual($0 as? PostureError, .movedTooMuch) }
    }

    func testCalibrationUsesMediansSoOneGlitchDoesntCount() throws {
        var frames = Array(repeating: frame(), count: 9)
        frames.append(frame(h: 0.9))
        let b = try PostureBaseline.calibrate(frames, at: t0)
        XCTAssertEqual(b.metrics.faceSize, 0.35, accuracy: 1e-9)
    }

    func testViewFromYawOrFromEarsWhenYawIsMissing() throws {
        XCTAssertEqual(try PostureBaseline.calibrate(Array(repeating: frame(yaw: 40), count: 8), at: t0).view, .angled)
        XCTAssertEqual(try PostureBaseline.calibrate(Array(repeating: frame(yaw: -10), count: 8), at: t0).view, .front)
        XCTAssertEqual(try PostureBaseline.calibrate(Array(repeating: frame(yaw: nil, ears: 1), count: 8), at: t0).view, .angled)
        XCTAssertEqual(try PostureBaseline.calibrate(Array(repeating: frame(yaw: nil, ears: 2), count: 8), at: t0).view, .front)
    }

    // MARK: Profiles

    func testProfileKeepsOneCalibrationPerDirection() throws {
        func b(_ yaw: Double, _ day: Double) throws -> PostureBaseline {
            try PostureBaseline.calibrate(Array(repeating: frame(yaw: yaw), count: 8), at: t0.addingTimeInterval(day * 86_400))
        }
        var p = PostureProfile(setupKey: "k", name: "Desk")
        p.add(try b(-45, 0))
        p.add(try b(-40, 1))            // same direction: replaces
        XCTAssertEqual(p.baselines.count, 1)
        XCTAssertEqual(p.baselines[0].metrics.yaw, -40)
        p.add(try b(0, 2))              // looking at the laptop: added
        p.add(try b(30, 3))
        p.add(try b(60, 4))             // fourth direction: the oldest goes
        XCTAssertEqual(p.baselines.map { $0.metrics.yaw! }, [0, 30, 60])
    }

    func testProfilesBySetup() throws {
        var all = PostureProfiles()
        let b = try baseline()
        all.add(b, setupKey: "builtin", name: "MacBook")
        all.add(b, setupKey: "builtin+monitor", name: "MacBook + Monitor")
        XCTAssertEqual(all.profile(for: "builtin")?.name, "MacBook")
        XCTAssertEqual(all.profile(for: "builtin+monitor")?.name, "MacBook + Monitor")
        XCTAssertNil(all.profile(for: "builtin+other"))
        let data = try JSONEncoder().encode(all)
        XCTAssertEqual(try JSONDecoder().decode(PostureProfiles.self, from: data), all)
    }

    // MARK: Detector

    func feed(_ d: PostureDetector, _ f: PoseFrame?, seconds: Double, from t: inout Double) -> PostureReading {
        var r = PostureReading(status: .noPerson)
        let end = t + seconds
        while t < end {
            r = d.add(f, at: t0.addingTimeInterval(t))
            t += 0.5
        }
        return r
    }

    func testProblemCountsOnlyAfterTenSeconds() throws {
        let d = PostureDetector(baselines: [try baseline()])
        var t = 0.0
        let close = frame(h: 0.45)       // 29% bigger: leaning in
        XCTAssertEqual(feed(d, close, seconds: 9, from: &t).status, .good)
        XCTAssertEqual(feed(d, close, seconds: 3, from: &t).status, .bad(.leaningIn))
        // Back to normal: clears within a few seconds.
        XCTAssertEqual(feed(d, frame(), seconds: 5, from: &t).status, .good)
    }

    func testShortGlitchesAreBridged() throws {
        let d = PostureDetector(baselines: [try baseline()])
        var t = 0.0
        _ = feed(d, frame(h: 0.45), seconds: 8, from: &t)
        _ = feed(d, nil, seconds: 2, from: &t)                  // 2 s without a face
        XCTAssertEqual(feed(d, frame(h: 0.45), seconds: 3, from: &t).status, .bad(.leaningIn), "the 2 s gap didn't restart the clock")
        let away = feed(d, nil, seconds: 5, from: &t)
        XCTAssertEqual(away.status, .noPerson, "a longer gap is someone leaving")
    }

    func testChecksThatCantBeMeasuredKeepTheirState() throws {
        // Slouch shown by the head-to-shoulder gap while the head stays put, then the shoulders drop
        // out of view for a moment.
        let d = PostureDetector(baselines: [try baseline()], enabled: [.slouching])
        var t = 0.0
        let sunk = frame(shoulderDrop: 0.3)
        _ = feed(d, sunk, seconds: 8, from: &t)
        _ = feed(d, frame(shoulders: false), seconds: 1.5, from: &t)
        XCTAssertEqual(feed(d, sunk, seconds: 3, from: &t).status, .bad(.slouching))
    }

    func testDisabledChecksStayQuiet() throws {
        let d = PostureDetector(baselines: [try baseline()], enabled: [.slouching])
        var t = 0.0
        XCTAssertEqual(feed(d, frame(h: 0.5), seconds: 20, from: &t).status, .good)
    }

    func testReadingListsTheChecksThatRan() throws {
        var t = 0.0
        let front = PostureDetector(baselines: [try baseline()])
        XCTAssertEqual(feed(front, frame(), seconds: 1, from: &t).checks, [.leaningIn, .slouching, .headDown, .leaningSideways])
        let side = try PostureBaseline.calibrate(Array(repeating: frame(yaw: -45, ears: 1), count: 8), at: t0)
        let angled = PostureDetector(baselines: [side], enabled: [.slouching, .headForward, .leaningSideways])
        XCTAssertEqual(feed(angled, frame(yaw: -45, ears: 1), seconds: 1, from: &t).checks, [.slouching, .headForward])
        XCTAssertEqual(feed(front, nil, seconds: 5, from: &t).checks, [], "nothing to show with no one in view")
    }

    func testWorstOverNamesTheNoticesProblemWhileItsOver() {
        var r = PostureReading(status: .good, scores: [.leaningIn: 0.4, .slouching: 1.3, .headDown: 1.8],
                               checks: [.leaningIn, .slouching, .headDown])
        XCTAssertEqual(r.worstOver, .headDown, "furthest over")
        r.confirmed = [.slouching]
        XCTAssertEqual(r.worstOver, .slouching, "the notice's problem")
        r.scores[.slouching] = 0.8
        XCTAssertEqual(r.worstOver, .headDown, "the notice's problem is under its limit again")
        r.scores = [.leaningIn: 0.9]
        XCTAssertNil(r.worstOver)
        XCTAssertFalse(r.isOver(.slouching), "not measured")
    }

    func testSensitivity() throws {
        let b = try baseline()
        // 20% bigger: as close as people sat while working in real logs, against a calibration taken
        // a little further back.
        let slightlyClose = frame(h: 0.35 * 1.2)
        var t = 0.0
        let strict = PostureDetector(baselines: [b], thresholds: PostureThresholds().scaled(by: .strict))
        XCTAssertEqual(feed(strict, slightlyClose, seconds: 12, from: &t).status, .bad(.leaningIn))
        t = 0
        XCTAssertEqual(feed(PostureDetector(baselines: [b]), slightlyClose, seconds: 12, from: &t).status, .good)
        t = 0
        let gentle = PostureDetector(baselines: [b], thresholds: PostureThresholds().scaled(by: .gentle))
        XCTAssertEqual(feed(gentle, slightlyClose, seconds: 12, from: &t).status, .good)
    }

    func testNoCalibrationNoVerdict() {
        XCTAssertEqual(PostureDetector(baselines: []).add(frame(), at: t0).status, .notCalibrated)
    }

    func testTurningAwayIsNotComparedButLeaningIsStill() throws {
        let b = try PostureBaseline.calibrate(Array(repeating: frame(yaw: -45, ears: 1), count: 8), at: t0)
        let t = PostureThresholds()
        let turned = try PostureMetrics(frame(yaw: -10, ears: 1))
        XCTAssertFalse(PostureScoring.comparable(turned, b, t))
        let leaned = try PostureMetrics(frame(cx: 0.67 + 0.35 * 0.8, yaw: -20, ears: 1))  // moved 0.8 face heights
        XCTAssertTrue(PostureScoring.comparable(leaned, b, t))
    }
}

// MARK: Lessons from real recordings

final class PostureRealDataTests: XCTestCase {
    func side(_ shoulders: [P2?], ears: [P2?] = [P2(0.94, 0.59), nil]) -> PoseFrame {
        var f = PoseFrame()
        f.face = FaceBox(cx: 0.80, cy: 0.54, w: 0.15, h: 0.197)
        f.yaw = -43
        f.pitch = -11
        f.nose = P2(0.70, 0.55)
        f.leftEar = ears[0]
        f.rightEar = ears[1]
        f.leftShoulder = shoulders[0]
        f.rightShoulder = shoulders[1]
        return f
    }

    func baseline(_ f: PoseFrame) throws -> PostureBaseline {
        try PostureBaseline.calibrate(Array(repeating: f, count: 10), at: Date())
    }

    func testOneShoulderMissingIsNotAMove() throws {
        // Recorded: shoulders at 0.68 and 1.06. With one of them missing, the mean moved by 0.19,
        // which read as the head moving 8 thresholds forward.
        let b = try baseline(side([P2(1.06, 0.30), P2(0.68, 0.31)]))
        XCTAssertEqual(b.view, .angled)
        for shoulders in [[P2(1.06, 0.30), nil], [nil, P2(0.68, 0.31)]] {
            let m = try PostureMetrics(side(shoulders))
            let s = PostureScoring.scores(m, vs: b, PostureThresholds())
            XCTAssertEqual(try XCTUnwrap(s[.headForward]), 0, accuracy: 0.05, "\(shoulders)")
            XCTAssertEqual(try XCTUnwrap(s[.slouching]), 0, accuracy: 0.05, "\(shoulders)")
        }
    }

    func testTurningTowardTheCameraIsNotLeaningIn() throws {
        // Recorded: facing the monitor at yaw -43 the face box was 0.197 high; turned to -15 it
        // was 0.226 without moving closer.
        XCTAssertEqual(PostureScoring.turnFactor(-43, from: -43), 1, accuracy: 1e-9)
        XCTAssertEqual(PostureScoring.turnFactor(-15, from: -43), 0.226 / 0.197, accuracy: 0.03)
        XCTAssertEqual(PostureScoring.turnFactor(nil, from: -43), 1)
        let b = try baseline(side([P2(1.06, 0.30), P2(0.68, 0.31)]))
        var turned = side([P2(1.06, 0.30), P2(0.68, 0.31)])
        turned.yaw = -25
        turned.face!.h = 0.197 * 1.08
        let s = PostureScoring.scores(try PostureMetrics(turned), vs: b, PostureThresholds())
        XCTAssertLessThan(try XCTUnwrap(s[.leaningIn]), 0.5)
    }

    func testWorkLogReplay() throws {
        let b = try baseline(side([P2(1.06, 0.30), P2(0.68, 0.31)]))
        var rec = PostureRecording(setupKey: "k", setupName: "Desk", createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                                   baselines: [b])
        var t = 0.0
        // 5 minutes sitting well, 3 slouched (head forward and down), then a 2-minute gap (away).
        while t < 300 { rec.frames.append(.init(t: t, label: "work", frame: side([P2(1.06, 0.30), P2(0.68, 0.31)]))); t += 0.5 }
        var slouched = side([P2(1.06, 0.30), P2(0.68, 0.31)], ears: [P2(0.80, 0.55), nil])
        slouched.face!.cx = 0.62
        slouched.face!.cy = 0.48
        while t < 480 { rec.frames.append(.init(t: t, label: "work", frame: slouched)); t += 0.5 }
        t = 600
        while t < 660 { rec.frames.append(.init(t: t, label: "work", frame: side([P2(1.06, 0.30), P2(0.68, 0.31)]))); t += 0.5 }

        let r = try XCTUnwrap(PostureWorkReplay.run(rec))
        XCTAssertEqual(r.notices.count, 1)
        XCTAssertEqual(try XCTUnwrap(r.notices.first).t, 300 + 30, accuracy: 3)   // 10 s to confirm, then 20 s
        XCTAssertGreaterThan(r.seconds - r.good - r.poor, 100, "the gap isn't judged")
        XCTAssertTrue(PostureWorkReplay.report(r).contains("Notices: 5:3"))
        // A guided recording is not a work log.
        XCTAssertNil(PostureWorkReplay.run(PostureRecording(setupKey: "k", setupName: "x", createdAt: Date())))
    }
}
