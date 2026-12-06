import Foundation

/// The MacBook's camera sits in the lid, so opening the screen further tilts it up: you appear lower
/// in the picture and your face reads as looking further down, as if you had slouched. Frames and
/// calibrations carry the lid angle on Macs that report it, and a frame is turned back to the lid
/// angle of the calibration it is compared with.
public enum LidTilt {
    /// 2 × tan(half the vertical field of view of the camera's 640x480 picture, the unit of `P2`).
    /// Provisional (about 46°), estimated from one lid change in a work log; the tilt test measures it.
    public static let k = 0.85
    /// Degrees further down Vision's pitch reads per degree the lid opens. Provisional, from the same
    /// lid change; the tilt test measures it.
    public static let pitchPerDegree = 1.0

    /// `f` as the camera would have seen it at the lid angle of calibration `b`. Heights in the picture
    /// (the face box's edges too) and the pitch change; sideways positions, yaw and roll stay.
    /// Unchanged unless both have a lid angle.
    public static func corrected(_ f: PoseFrame, to b: PostureBaseline, pitchDownSign: Double) -> PoseFrame {
        guard let now = f.lid, let then = b.lid, now != then else { return f }
        let d = (now - then) * .pi / 180
        // A point seen at angle a above the camera's axis is at y = 0.5 + tan(a) / k (y from the bottom).
        func y(_ y: Double) -> Double { 0.5 + tan(atan((y - 0.5) * k) + d) / k }
        func p(_ q: P2?) -> P2? { q.map { P2($0.x, y($0.y)) } }
        var c = f
        if let box = f.face {
            let top = y(box.cy + box.h / 2), bottom = y(box.cy - box.h / 2)
            c.face = FaceBox(cx: box.cx, cy: (top + bottom) / 2, w: box.w, h: top - bottom)
        }
        c.pitch = f.pitch.map { $0 - (now - then) * pitchPerDegree * pitchDownSign }
        c.nose = p(f.nose)
        c.leftEye = p(f.leftEye)
        c.rightEye = p(f.rightEye)
        c.leftEar = p(f.leftEar)
        c.rightEar = p(f.rightEar)
        c.leftShoulder = p(f.leftShoulder)
        c.rightShoulder = p(f.rightShoulder)
        return c
    }
}
