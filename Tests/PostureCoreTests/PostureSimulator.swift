import Foundation
@testable import PostureCore

// A small 3D model of a seated person's upper body, seen by a pinhole camera, used to produce the
// same numbers Vision would. World units are metres: +y is up, +z is the way you face (toward your
// main screen), +x is your left. The origin is between your shoulders when sitting well.

struct V3 {
    var x, y, z: Double
    init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    static func + (a: V3, b: V3) -> V3 { V3(a.x + b.x, a.y + b.y, a.z + b.z) }
    static func - (a: V3, b: V3) -> V3 { V3(a.x - b.x, a.y - b.y, a.z - b.z) }
    static func * (a: V3, s: Double) -> V3 { V3(a.x * s, a.y * s, a.z * s) }
    func dot(_ b: V3) -> Double { x * b.x + y * b.y + z * b.z }
    func cross(_ b: V3) -> V3 { V3(y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x) }
    var length: Double { sqrt(dot(self)) }
    var unit: V3 { self * (1 / length) }
}

private func rad(_ d: Double) -> Double { d * .pi / 180 }

struct Body {
    static let headParts = ["neck", "leftEar", "rightEar", "leftEye", "rightEye", "nose", "forehead", "chin", "leftCheek", "rightCheek"]
    static let faceParts = ["leftEye", "rightEye", "nose", "forehead", "chin", "leftCheek", "rightCheek"]

    var p: [String: V3] = [
        "leftShoulder": V3(0.19, 0, 0), "rightShoulder": V3(-0.19, 0, 0),
        "neck": V3(0, 0.06, -0.01),
        "leftEar": V3(0.075, 0.24, -0.005), "rightEar": V3(-0.075, 0.24, -0.005),
        "leftEye": V3(0.032, 0.265, 0.085), "rightEye": V3(-0.032, 0.265, 0.085),
        "nose": V3(0, 0.235, 0.105),
        "forehead": V3(0, 0.34, 0.075), "chin": V3(0, 0.13, 0.075),
        "leftCheek": V3(0.065, 0.24, 0.06), "rightCheek": V3(-0.065, 0.24, 0.06),
    ]
    /// Direction the face points, and the head's and torso's left.
    var faceForward = V3(0, 0, 1)
    var headLeft = V3(1, 0, 0)
    var bodyLeft = V3(1, 0, 0)

    mutating func moveHead(_ d: V3) { for k in Self.headParts { p[k] = p[k]! + d } }
    mutating func moveShoulders(_ d: V3) { for k in ["leftShoulder", "rightShoulder"] { p[k] = p[k]! + d } }
    mutating func moveAll(_ d: V3) { for k in p.keys { p[k] = p[k]! + d } }

    /// Tilts the head down (positive) about the neck.
    mutating func pitchHead(_ deg: Double) {
        let a = rad(deg), c = cos(a), s = sin(a)
        let pivot = p["neck"]!
        func rot(_ v: V3) -> V3 { V3(v.x, v.y * c - v.z * s, v.y * s + v.z * c) }
        for k in Self.headParts where k != "neck" { p[k] = pivot + rot(p[k]! - pivot) }
        faceForward = rot(faceForward)
        headLeft = rot(headLeft)
    }

    /// Turns the head toward your left (positive) about the neck.
    mutating func turnHead(_ deg: Double) {
        let a = rad(deg), c = cos(a), s = sin(a)
        let pivot = p["neck"]!
        func rot(_ v: V3) -> V3 { V3(v.x * c + v.z * s, v.y, -v.x * s + v.z * c) }
        for k in Self.headParts where k != "neck" { p[k] = pivot + rot(p[k]! - pivot) }
        faceForward = rot(faceForward)
        headLeft = rot(headLeft)
    }

    /// Leans the whole upper body toward your left (positive) about the hips.
    mutating func leanSideways(_ deg: Double) {
        let a = rad(deg), c = cos(a), s = sin(a)
        let hip = V3(0, -0.45, 0)
        func rot(_ v: V3) -> V3 { V3(v.x * c + v.y * s, -v.x * s + v.y * c, v.z) }
        for k in p.keys { p[k] = hip + rot(p[k]! - hip) }
        faceForward = rot(faceForward)
        headLeft = rot(headLeft)
        bodyLeft = rot(bodyLeft)
    }
}

/// Poses by recording label. `amount` scales the pose (1 = a clear, ordinary example).
func apply(_ label: String, to b: inout Body, amount: Double = 1, cameraAngle: Double) {
    switch label {
    case "slouch":
        b.moveShoulders(V3(0, -0.035, 0.04) * amount)
        b.moveHead(V3(0, -0.07, 0.06) * amount)
        b.pitchHead(10 * amount)
    case "leanIn":
        b.moveAll(V3(0, -0.03, 0.14) * amount)
        b.moveHead(V3(0, 0, 0.03) * amount)
    case "headForward":
        b.moveHead(V3(0, -0.015, 0.07) * amount)
    case "headDown":
        b.pitchHead(30 * amount)
    case "leanLeft":
        b.leanSideways(10 * amount)
    case "leanRight":
        b.leanSideways(-10 * amount)
    case "monitorLeft":
        // Reading the far left or right of a wide monitor: the head turns, posture doesn't change.
        b.turnHead(15 * amount)
    case "monitorRight":
        b.turnHead(-15 * amount)
    case "otherScreen":
        // Look at the laptop (where the camera is); with the camera in front there is no other screen.
        b.turnHead(cameraAngle)
    default:
        break
    }
}

struct Camera {
    var position: V3
    var forward: V3
    var right: V3
    var up: V3
    /// The MacBook camera (see `LidTilt.k`), in Posture's units (see `P2`).
    var focal = 1 / LidTilt.k

    /// A camera `distance` metres away, `angle` degrees toward your left (negative: your right),
    /// at `height` metres relative to your shoulders, aimed at your head.
    init(angle: Double, distance: Double = 0.6, height: Double = 0.12) {
        position = V3(sin(rad(angle)) * distance, height, cos(rad(angle)) * distance)
        forward = (V3(0, 0.24, 0) - position).unit
        right = forward.cross(V3(0, 1, 0)).unit
        up = right.cross(forward)
    }

    func project(_ w: V3) -> P2? {
        let v = w - position
        let depth = v.dot(forward)
        guard depth > 0.05 else { return nil }
        return P2(2.0 / 3 + focal * v.dot(right) / depth, 0.5 + focal * v.dot(up) / depth)
    }

    /// The portrait picture: 46° wide and 59° high.
    func inFrame(_ q: P2) -> Bool { abs(q.x - 2.0 / 3) <= 0.49 && abs(q.y - 0.5) <= 0.65 }
}

/// Deterministic noise.
struct Noise {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
    /// Normally distributed, mean 0.
    mutating func gauss(_ sigma: Double) -> Double {
        let u = max(next(), 1e-12), v = next()
        return sigma * sqrt(-2 * log(u)) * cos(2 * .pi * v)
    }
}

/// What Vision would report for `body` seen by `cam`, with measurement jitter.
func observePose(_ body: Body, _ cam: Camera, noise: inout Noise, jitter: Double = 0.004) -> PoseFrame? {
    let headCenter = (body.p["leftEar"]! + body.p["rightEar"]!) * 0.5
    let toCam = (cam.position - headCenter).unit
    // Vision finds faces turned up to about 75° away.
    guard body.faceForward.dot(toCam) > cos(rad(75)) else { return nil }

    func seen(_ k: String) -> P2? {
        guard let q = cam.project(body.p[k]!), cam.inFrame(q) else { return nil }
        return P2(q.x + noise.gauss(jitter), q.y + noise.gauss(jitter))
    }
    let face = Body.faceParts.compactMap { cam.project(body.p[$0]!) }
    guard face.count == Body.faceParts.count else { return nil }
    let xs = face.map(\.x), ys = face.map(\.y)
    let ff = body.faceForward
    let flat = V3(ff.x, 0, ff.z).unit, flatCam = V3(toCam.x, 0, toCam.z).unit
    let yaw = atan2(flat.cross(flatCam).y, flat.dot(flatCam)) * 180 / .pi
    // Vision draws a smaller box for a face seen from the side (measured: about the square root
    // of cos(yaw)), so turning changes the face size as leaning does.
    let sizeJitter = (1 + noise.gauss(0.012)) * cos(rad(yaw)).squareRoot()

    var f = PoseFrame()
    f.face = FaceBox(cx: (xs.min()! + xs.max()!) / 2 + noise.gauss(jitter), cy: (ys.min()! + ys.max()!) / 2 + noise.gauss(jitter),
                     w: (xs.max()! - xs.min()!) * sizeJitter, h: (ys.max()! - ys.min()!) * sizeJitter)

    // Face angles relative to the camera.
    f.yaw = yaw + noise.gauss(2)
    f.pitch = asin(-ff.y) * 180 / .pi + noise.gauss(2)
    f.nose = seen("nose")
    f.leftEye = seen("leftEye")
    f.rightEye = seen("rightEye")
    if let l = f.leftEye, let r = f.rightEye {
        f.roll = atan2(l.y - r.y, l.x - r.x) * 180 / .pi + noise.gauss(2)
    }
    // An ear is hidden when it faces away from the camera; a shoulder when it is well behind you.
    if body.headLeft.dot((cam.position - body.p["leftEar"]!).unit) > -0.15 { f.leftEar = seen("leftEar") }
    if (body.headLeft * -1).dot((cam.position - body.p["rightEar"]!).unit) > -0.15 { f.rightEar = seen("rightEar") }
    if body.bodyLeft.dot((cam.position - body.p["leftShoulder"]!).unit) > -0.4 { f.leftShoulder = seen("leftShoulder") }
    if (body.bodyLeft * -1).dot((cam.position - body.p["rightShoulder"]!).unit) > -0.4 { f.rightShoulder = seen("rightShoulder") }
    // Vision often misses one of a pair for a frame or two (about one frame in five in recordings).
    if f.leftShoulder != nil, f.rightShoulder != nil, noise.next() < 0.2 {
        if noise.next() < 0.5 { f.leftShoulder = nil } else { f.rightShoulder = nil }
    }
    if f.leftEar != nil, f.rightEar != nil, noise.next() < 0.1 {
        if noise.next() < 0.5 { f.leftEar = nil } else { f.rightEar = nil }
    }
    return f
}

/// Small natural movement while sitting: swaying, glancing around, nodding.
func sway(_ b: inout Body, t: Double, phase: Double, scale: Double = 1) {
    b.moveAll(V3(0.010 * sin(0.17 * t + phase), 0.006 * sin(0.19 * t + 2 * phase), 0.012 * sin(0.13 * t + 3 * phase)) * scale)
    b.turnHead(5 * scale * sin(0.3 * t + 4 * phase))
    b.pitchHead(3 * scale * sin(0.23 * t + 5 * phase))
}

/// A guided session (`PostureRecording.script`) acted out in front of a camera at `cameraAngle`.
func simulateSession(cameraAngle: Double, seed: UInt64 = 1, height: Double = 0.12, distance: Double = 0.6,
                     amount: Double = 1, swayScale: Double = 1) -> PostureRecording {
    let cam = Camera(angle: cameraAngle, distance: distance, height: height)
    var noise = Noise(seed: seed)
    let phase = noise.next() * 6
    var rec = PostureRecording(setupKey: "sim", setupName: "Simulated", createdAt: Date(timeIntervalSince1970: 1_800_000_000))
    var t = 0.0
    func add(_ label: String, pose: String, seconds: Double) {
        var s = 0.0
        while s < seconds {
            var b = Body()
            apply(pose, to: &b, amount: amount, cameraAngle: cameraAngle)
            sway(&b, t: t, phase: phase, scale: swayScale)
            let frame = label == "away" ? nil : observePose(b, cam, noise: &noise)
            rec.frames.append(.init(t: t, label: label, frame: frame))
            s += 0.5
            t += 0.5
        }
    }
    for (i, step) in PostureRecording.script.enumerated() {
        if i > 0 { add("transition", pose: "good", seconds: PostureRecording.transition) }
        add(step.label, pose: step.label, seconds: step.seconds)
    }
    return rec
}
