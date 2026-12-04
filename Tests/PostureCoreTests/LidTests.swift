import XCTest
@testable import PostureCore

/// The lid correction: the MacBook's camera tilts with its screen.
final class LidTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// A camera like the MacBook's (`LidTilt.k`), `angle` degrees to your side. With the lid at 105° it
    /// looks at your head; each degree further open tilts it up by one.
    func camera(angle: Double, lid: Double) -> Camera {
        var c = Camera(angle: angle, distance: 0.75)
        c.focal = 1 / LidTilt.k
        let a = (lid - 105) * .pi / 180
        (c.forward, c.up) = (c.forward * cos(a) + c.up * sin(a), c.up * cos(a) - c.forward * sin(a))
        return c
    }

    /// What Vision would report with the lid at `lid`. Its pitch reads further down as the lid opens,
    /// as in the real lid change behind `LidTilt.pitchPerDegree`.
    func view(_ pose: String, angle: Double, lid: Double, seed: UInt64 = 1, t: Double = 0, sway amount: Double = 0) -> PoseFrame? {
        var b = Body()
        apply(pose, to: &b, cameraAngle: angle)
        sway(&b, t: t, phase: 1, scale: amount)
        var noise = Noise(seed: seed)
        var f = observePose(b, camera(angle: angle, lid: lid), noise: &noise, jitter: amount == 0 ? 0 : 0.004)
        f?.pitch? += (lid - 105) * LidTilt.pitchPerDegree
        f?.lid = lid
        return f
    }

    func calibration(angle: Double) throws -> PostureBaseline {
        try PostureBaseline.calibrate((1...10).compactMap { view("good", angle: angle, lid: 105, seed: $0) }, at: t0)
    }

    func scores(_ f: PoseFrame, _ b: PostureBaseline) throws -> [PostureIssue: Double] {
        PostureScoring.scores(try PostureMetrics(f), vs: b, PostureThresholds())
    }

    func testCorrectedFramesScoreAsAtTheCalibrationsLidAngle() throws {
        for angle in [0.0, -45] {
            let b = try calibration(angle: angle)
            XCTAssertEqual(b.lid, 105)
            for change in [-10.0, -5, -2, 2, 5, 10] {
                for pose in ["good", "slouch", "headDown"] {
                    let then = try scores(XCTUnwrap(view(pose, angle: angle, lid: 105)), b)
                    let now = try scores(LidTilt.corrected(XCTUnwrap(view(pose, angle: angle, lid: 105 + change)), to: b, pitchDownSign: 1), b)
                    for (issue, score) in then {
                        guard let s = now[issue] else { continue }      // shoulders out of view
                        // Sideways positions aren't corrected, which moves head-forward a little from the side.
                        XCTAssertEqual(s, score, accuracy: issue == .headForward ? 0.4 : 0.1, "camera at \(angle)°, lid \(change)°, \(pose): \(issue)")
                    }
                }
            }
            let uncorrected = try scores(XCTUnwrap(view("good", angle: angle, lid: 115)), b)
            XCTAssertGreaterThan(uncorrected[.slouching] ?? 0, 1, "uncorrected, sitting well reads as slouching")
        }
    }

    func testAfterATenDegreeLidChangeSittingWellIsFineAndSlouchingIsCaught() throws {
        for angle in [0.0, -45] {
            let detector = PostureDetector(baselines: [try calibration(angle: angle)])
            for lid in [95.0, 115] {
                var t = 0.0
                func confirmed(_ pose: String, seconds: Double, lidKnown: Bool = true) -> Set<PostureIssue> {
                    detector.reset()
                    var out: Set<PostureIssue> = []
                    for _ in 0..<Int(seconds * 2) {
                        var f = view(pose, angle: angle, lid: lid, seed: UInt64(t * 2), t: t, sway: 1)
                        if !lidKnown { f?.lid = nil }
                        out.formUnion(detector.add(f, at: t0.addingTimeInterval(t)).confirmed)
                        t += 0.5
                    }
                    return out
                }
                let what = "camera at \(angle)°, lid at \(lid)°"
                XCTAssertEqual(confirmed("good", seconds: 120), [], what)
                XCTAssertFalse(confirmed("slouch", seconds: 30).isDisjoint(with: [.slouching, .leaningIn, .headForward]), what)
                if lid > 105 {
                    XCTAssertTrue(confirmed("good", seconds: 30, lidKnown: false).contains(.slouching), "\(what): without the lid angle")
                }
            }
        }
    }

    func testNoCorrectionWithoutBothLidAngles() throws {
        var b = try calibration(angle: 0)
        let f = try XCTUnwrap(view("good", angle: 0, lid: 115))
        var noLid = f
        noLid.lid = nil
        XCTAssertNotEqual(LidTilt.corrected(f, to: b, pitchDownSign: 1), f)
        XCTAssertEqual(LidTilt.corrected(noLid, to: b, pitchDownSign: 1), noLid)
        b.lid = nil
        XCTAssertEqual(LidTilt.corrected(f, to: b, pitchDownSign: 1), f)
    }

    func testACalibrationWithTheLidAngleReplacesThoseWithout() throws {
        var front = try calibration(angle: 0), side = try calibration(angle: -45)
        front.lid = nil
        side.lid = nil
        var p = PostureProfile(setupKey: "k", name: "Desk")
        p.add(front)
        p.add(side)
        XCTAssertEqual(p.baselines.count, 2, "without the sensor, as before")
        let new = try calibration(angle: -45)
        p.add(new)
        XCTAssertEqual(p.baselines, [new], "the old front calibration can't follow the lid either")
    }
}
