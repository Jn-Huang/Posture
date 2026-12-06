import CoreGraphics
import CoreImage
import XCTest
@testable import PostureCore

/// Shoulders from the person's outline, on drawn masks: 100 columns by 120 rows, a head over a neck and
/// shoulders that slope down outward. Then the half-size picture body pose looks at from the side, and
/// shoulders found different ways not being compared.
final class ShoulderTests: XCTestCase {
    static let width = 100, height = 120
    /// The face, in Vision's coordinates (y up): columns 38-62, rows 15-55 from the top.
    let face = CGRect(x: 0.38, y: 1 - 55.0 / 120, width: 0.24, height: 40.0 / 120)

    /// `top(column)`: the first row of the body in that column. Values are 0 or 255 unless `soft`.
    func mask(top: (Int) -> Double = { 70 + 0.3 * Double(max(0, abs($0 - 50) - 10)) },
              hair: Bool = false, soft: Bool = false) -> PersonOutline {
        var v = [UInt8](repeating: 0, count: Self.width * Self.height)
        for r in 0..<Self.height {
            for c in 0..<Self.width {
                let head = abs(c - 50) <= 12 && (15...55).contains(r)
                let neck = abs(c - 50) <= 8 && r > 55
                let long = hair && abs(c - 50) <= 30 && (15...80).contains(r)
                // How far into the body this pixel's centre is, in rows.
                let depth = Double(r) + 0.5 - top(c)
                let body = soft ? min(1, max(0, depth + 0.5)) : (depth > 0 ? 1 : 0)
                v[r * Self.width + c] = (head || neck || long) ? 255 : UInt8((body * 255).rounded())
            }
        }
        return PersonOutline(width: Self.width, height: Self.height, values: v)
    }

    func testShouldersOneFaceWidthOutWhereTheOutlineStarts() throws {
        let s = mask().shoulders(face: face)
        let left = try XCTUnwrap(s.left), right = try XCTUnwrap(s.right)
        XCTAssertEqual(left.x, 0.74, accuracy: 1e-9, "the person's left is the picture's right")
        XCTAssertEqual(right.x, 0.26, accuracy: 1e-9)
        // In columns 74 and 26 the body starts 74.2 rows down; a mask of whole pixels is within half a row.
        XCTAssertEqual(left.y, 1 - 74.2 / 120, accuracy: 0.5 / 120)
        XCTAssertEqual(right.y, left.y, accuracy: 1e-9)
    }

    func testOneShoulderLowerReadsAsATilt() throws {
        let s = mask(top: { 70 + 0.3 * Double(max(0, abs($0 - 50) - 10)) + ($0 < 50 ? 6 : 0) }).shoulders(face: face)
        let left = try XCTUnwrap(s.left), right = try XCTUnwrap(s.right)
        XCTAssertEqual((left.y - right.y) * 120, 6, accuracy: 0.5)
    }

    func testASoftEdgeIsReadBetweenRows() throws {
        // The edge at row 74.6: Vision's masks fade over a pixel or two.
        let s = mask(top: { _ in 74.6 }, soft: true).shoulders(face: face)
        XCTAssertEqual(try XCTUnwrap(s.left).y, 1 - 74.6 / 120, accuracy: 0.1 / 120)
    }

    func testNothingWhereTheLineStartsInsideTheOutline() {
        // Long hair over the shoulders: the outline there isn't the shoulders.
        let s = mask(hair: true).shoulders(face: face)
        XCTAssertNil(s.left)
        XCTAssertNil(s.right)
    }

    func testNothingWhenTheShouldersAreBelowThePicture() {
        let s = mask(top: { _ in 130 }).shoulders(face: face)
        XCTAssertNil(s.left)
        XCTAssertNil(s.right)
    }

    func testNothingWhenTheLineIsOffThePicture() {
        let wide = CGRect(x: 0.3, y: face.minY, width: 0.5, height: face.height)
        let s = mask().shoulders(face: wide)
        XCTAssertNil(s.left, "0.55 + 0.5 is past the right edge")
        XCTAssertNotNil(s.right)
    }

    // MARK: The picture at half size

    func testThePictureAtHalfSizeIsWherePointsAreMappedBackFrom() throws {
        let picture = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 480, height: 636))
        let canvas = HalfPicture.canvas(picture)
        XCTAssertEqual(canvas.extent, picture.extent)
        let context = CIContext()
        func value(_ x: Double, _ y: Double) -> Int {
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(canvas, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: x * 480, y: y * 636, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return Int(pixel[0])
        }
        // On the canvas the picture fills 0.25-0.75 across and the top half: just inside its edges, and just outside.
        for (x, y) in [(0.26, 0.51), (0.74, 0.51), (0.26, 0.99), (0.74, 0.99)] { XCTAssertEqual(value(x, y), 255, "\(x), \(y)") }
        for (x, y) in [(0.24, 0.75), (0.76, 0.75), (0.5, 0.49), (0.5, 0.1)] { XCTAssertEqual(value(x, y), 128, accuracy: 2, "\(x), \(y)") }
        // A point found at the picture's corners there is at its corners.
        let low = HalfPicture.picture(CGPoint(x: 0.25, y: 0.5)), high = HalfPicture.picture(CGPoint(x: 0.75, y: 1))
        XCTAssertEqual(low.x, 0, accuracy: 1e-12)
        XCTAssertEqual(low.y, 0, accuracy: 1e-12)
        XCTAssertEqual(high.x, 1, accuracy: 1e-12)
        XCTAssertEqual(high.y, 1, accuracy: 1e-12)
    }

    // MARK: Shoulders found different ways aren't compared

    func frame(shoulderY: Double, source: ShoulderSource?) -> PoseFrame {
        var f = PoseFrame()
        f.face = FaceBox(cx: 0.67, cy: 0.6, w: 0.3, h: 0.35)
        f.yaw = 0
        f.leftShoulder = P2(0.97, shoulderY)
        f.rightShoulder = P2(0.37, shoulderY)
        f.shoulderSource = source
        return f
    }

    func testShouldersFoundDifferentlyAreNotCompared() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let b = try PostureBaseline.calibrate(Array(repeating: frame(shoulderY: 0.3, source: .outline), count: 10), at: t0)
        XCTAssertEqual(b.metrics.shoulderSource, .outline)
        // Shoulders 0.12 higher, with the head still: the gap to the head shrinks by 40%.
        let raised = try PostureMetrics(frame(shoulderY: 0.42, source: .outline))
        XCTAssertGreaterThan(try XCTUnwrap(PostureScoring.scores(raised, vs: b, PostureThresholds())[.slouching]), 1)
        // The same points found another way: judged from the head alone, which hasn't moved.
        for other in [ShoulderSource.halfSizePose, nil] {
            let elsewhere = try PostureMetrics(frame(shoulderY: 0.42, source: other))
            XCTAssertNil(PostureScoring.scores(elsewhere, vs: b, PostureThresholds())[.slouching])
            XCTAssertEqual(PostureScoring.scores(elsewhere, vs: b, PostureThresholds())[.leaningSideways] ?? 0, 0, accuracy: 1e-9)
        }
    }

    func testACalibrationUsesTheWayMostOfItsFramesFoundTheShoulders() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let frames = Array(repeating: frame(shoulderY: 0.1, source: .outline), count: 3)
            + Array(repeating: frame(shoulderY: 0.3, source: .halfSizePose), count: 5)
            + Array(repeating: frame(shoulderY: 0.2, source: nil), count: 2)
        let b = try PostureBaseline.calibrate(frames, at: t0)
        XCTAssertEqual(b.metrics.shoulderSource, .halfSizePose)
        XCTAssertEqual(try XCTUnwrap(b.metrics.shoulderY), 0.3, accuracy: 1e-9, "the others' shoulders left out")
    }
}
