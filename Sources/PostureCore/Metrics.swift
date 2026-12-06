import Foundation

// MARK: Raw input

/// A point in the camera's picture, measured in heights of its 640x480 picture: y runs from 0 (bottom)
/// to 1 (top) and x from 0 to 4/3, so a distance means the same thing in both directions. The taller
/// picture used where the camera has one (see `vision`) reaches from -0.16 to 1.16 up, 0.17 to 1.17 across.
public struct P2: Codable, Equatable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    /// A point Vision found at (x, y), 0...1 across and up a `width` x `height` picture. The 1328x1760
    /// picture (or one scaled from it) is the 640x480 one's sensor area (1760x1328 at full size) turned
    /// upright: centred on it, a third taller and a quarter narrower.
    public static func vision(_ x: Double, _ y: Double, width: Int, height: Int) -> P2 {
        let aspect = Double(width) / Double(max(1, height))
        if abs(aspect - 1328.0 / 1760) < 0.005 { return P2(2.0 / 3 + x - 0.5, 0.5 + (y - 0.5) * 1760 / 1328) }
        return P2(x * aspect, y)
    }

    /// Whether `vision` can place points from a `width` x `height` picture in these units: a 4:3 picture
    /// or the 1328x1760 one (or one scaled from either). Others, 16:9 or square, show a different part of
    /// the room, so their points can't be compared with a calibration.
    public static func canPlace(width: Int, height: Int) -> Bool {
        let aspect = Double(width) / Double(max(1, height))
        return abs(aspect - 4.0 / 3) < 0.01 || abs(aspect - 1328.0 / 1760) < 0.005
    }
}

/// The face rectangle Vision found, in the same units (center and size).
public struct FaceBox: Codable, Equatable {
    public var cx: Double
    public var cy: Double
    public var w: Double
    public var h: Double
    public init(cx: Double, cy: Double, w: Double, h: Double) { self.cx = cx; self.cy = cy; self.w = w; self.h = h }
}

/// What Vision found in one camera frame, and the lid angle. Only raw values, so a recording can be
/// analysed again after the formulas change. Body points are present only when Vision is reasonably
/// sure of them.
public struct PoseFrame: Codable, Equatable {
    public var face: FaceBox?
    /// Face angles in degrees, as Vision reports them (relative to the camera).
    public var yaw: Double?
    public var pitch: Double?
    public var roll: Double?
    public var nose: P2?
    public var leftEye: P2?
    public var rightEye: P2?
    public var leftEar: P2?
    public var rightEar: P2?
    public var leftShoulder: P2?
    public var rightShoulder: P2?
    /// How the shoulder points were found (nil: body pose on the whole picture, in older recordings).
    public var shoulderSource: ShoulderSource?
    /// The MacBook's lid angle in degrees (see `LidTilt`), on Macs that report it.
    public var lid: Double?

    public init() {}
}

// MARK: Measurements

/// Numbers derived from one frame. Positions are in frame heights; angles in degrees.
public struct PostureMetrics: Codable, Equatable {
    /// Face height: grows as you get closer to the camera.
    public var faceSize: Double
    public var headX: Double
    public var headY: Double
    public var yaw: Double?
    public var pitch: Double?
    public var roll: Double?
    /// Mean of the visible ears.
    public var earX: Double?
    public var earY: Double?
    public var earCount: Int
    /// Height of the visible shoulders (mean).
    public var shoulderY: Double?
    public var shoulderCount: Int
    /// Left minus right shoulder height over shoulder width (both shoulders needed).
    public var shoulderTilt: Double?
    /// Nose minus ears, horizontally, over face size: which way the face points in the frame.
    public var noseOffset: Double?
    /// Each ear and shoulder on its own. Vision often finds only one of a pair, and the mean of one
    /// point is not the mean of two, so frames are compared point by point (see `PostureScoring`).
    public var leftEar: P2?
    public var rightEar: P2?
    public var leftShoulder: P2?
    public var rightShoulder: P2?
    public var shoulderSource: ShoulderSource?

    public init(_ f: PoseFrame) throws {
        guard let face = f.face, face.h > 0.02 else { throw PostureError.noFace }
        faceSize = face.h
        headX = face.cx
        headY = face.cy
        yaw = f.yaw
        pitch = f.pitch
        roll = f.roll
        let ears = [f.leftEar, f.rightEar].compactMap { $0 }
        earCount = ears.count
        if !ears.isEmpty {
            earX = ears.map(\.x).mean
            earY = ears.map(\.y).mean
        }
        let shoulders = [f.leftShoulder, f.rightShoulder].compactMap { $0 }
        shoulderCount = shoulders.count
        if !shoulders.isEmpty { shoulderY = shoulders.map(\.y).mean }
        if let l = f.leftShoulder, let r = f.rightShoulder {
            let width = hypot(l.x - r.x, l.y - r.y)
            if width > 0.5 * face.h { shoulderTilt = (l.y - r.y) / width }
        }
        if let nose = f.nose, let ex = earX { noseOffset = (nose.x - ex) / face.h }
        leftEar = f.leftEar
        rightEar = f.rightEar
        leftShoulder = f.leftShoulder
        rightShoulder = f.rightShoulder
        shoulderSource = f.shoulderSource
    }

    /// As if the shoulders weren't in view.
    mutating func forgetShoulders() {
        shoulderY = nil
        shoulderCount = 0
        shoulderTilt = nil
        leftShoulder = nil
        rightShoulder = nil
    }
}

public enum PostureError: Error, Equatable {
    case noFace
    case notEnoughFrames(found: Int, needed: Int)
    case movedTooMuch
}

// MARK: Baseline (your good posture, for one way of looking at the screen)

public enum CalibrationWarning: String, Codable, CaseIterable {
    case steepAngle, shouldersNotVisible, faceSmall

    public var message: String {
        switch self {
        case .steepAngle:
            return "The camera sees you from far to the side. Leaning in can turn your face out of its view; turning the laptop a little toward you helps."
        case .shouldersNotVisible:
            return "Posture couldn't see your shoulders, so slouching is judged from your head alone. Tilting the screen a little toward you helps."
        case .faceSmall:
            return "You're far from the camera, so small changes are hard to see."
        }
    }
}

/// How the camera sees you: straight on, or from the side (a laptop next to an external monitor).
public enum CameraView: String, Codable {
    case front, angled
}

public struct PostureBaseline: Codable, Equatable {
    /// Medians over the calibration frames.
    public var metrics: PostureMetrics
    public var view: CameraView
    /// +1 if you face toward +x in the frame, -1 toward -x, 0 if the camera is in front of you.
    public var facing: Double
    public var createdAt: Date
    /// The lid angle while calibrating, on Macs that report it.
    public var lid: Double?

    /// Turned this far (yaw) from the camera, the camera sees you from the side.
    public static let angledYaw: Double = 25
    public static let minFrames = 8

    /// Builds a baseline from frames taken while you sit well, at your usual distance.
    public static func calibrate(_ frames: [PoseFrame], at date: Date) throws -> PostureBaseline {
        var ms = frames.compactMap { try? PostureMetrics($0) }
        guard ms.count >= minFrames else { throw PostureError.notEnoughFrames(found: ms.count, needed: minFrames) }
        // One way of finding the shoulders for the whole calibration: the one most frames used.
        let sources: [ShoulderSource?] = [.outline, .halfSizePose, nil]
        let source = sources.max { a, b in ms.filter { $0.shoulderSource == a }.count < ms.filter { $0.shoulderSource == b }.count }!
        for i in ms.indices where ms[i].shoulderSource != source { ms[i].forgetShoulders() }
        let size = ms.map(\.faceSize).median!
        // Holding still matters: a baseline taken while moving is not a baseline.
        let ys = ms.map(\.headY)
        guard (ys.max()! - ys.min()!) / size < 0.6 else { throw PostureError.movedTooMuch }

        func med(_ k: KeyPath<PostureMetrics, Double?>) -> Double? { ms.compactMap { $0[keyPath: k] }.median }
        func medIfMost(_ k: KeyPath<PostureMetrics, Double?>) -> Double? {
            let v = ms.compactMap { $0[keyPath: k] }
            return v.count * 2 >= ms.count ? v.median : nil
        }
        var m = ms[ms.count / 2]
        m.faceSize = size
        m.headX = ms.map(\.headX).median!
        m.headY = ys.median!
        m.yaw = med(\.yaw)
        m.pitch = med(\.pitch)
        m.roll = med(\.roll)
        m.earX = medIfMost(\.earX)
        m.earY = medIfMost(\.earY)
        m.earCount = Int(ms.map { Double($0.earCount) }.median!.rounded())
        m.shoulderY = medIfMost(\.shoulderY)
        m.shoulderCount = Int(ms.map { Double($0.shoulderCount) }.median!.rounded())
        m.shoulderTilt = medIfMost(\.shoulderTilt)
        m.noseOffset = medIfMost(\.noseOffset)
        func medPoint(_ k: KeyPath<PostureMetrics, P2?>) -> P2? {
            let v = ms.compactMap { $0[keyPath: k] }
            guard v.count * 2 >= ms.count else { return nil }
            return P2(v.map(\.x).median!, v.map(\.y).median!)
        }
        m.leftEar = medPoint(\.leftEar)
        m.rightEar = medPoint(\.rightEar)
        m.leftShoulder = medPoint(\.leftShoulder)
        m.rightShoulder = medPoint(\.rightShoulder)
        m.shoulderSource = source

        let view = classify(m)
        var facing = 0.0
        if view == .angled, let off = m.noseOffset, abs(off) > 0.05 { facing = off > 0 ? 1 : -1 }
        return PostureBaseline(metrics: m, view: view, facing: facing, createdAt: date, lid: frames.compactMap(\.lid).median)
    }

    /// Things about this calibration that make the checks less reliable.
    public var warnings: [CalibrationWarning] {
        var w: [CalibrationWarning] = []
        if let yaw = metrics.yaw, abs(yaw) > 55 { w.append(.steepAngle) }
        if metrics.shoulderCount == 0 { w.append(.shouldersNotVisible) }
        if metrics.faceSize < 0.12 { w.append(.faceSmall) }
        return w
    }

    static func classify(_ m: PostureMetrics) -> CameraView {
        if let yaw = m.yaw { return abs(yaw) >= angledYaw ? .angled : .front }
        // No face angle: with both ears in view and the nose between them, the camera is in front.
        if m.earCount >= 2, let off = m.noseOffset { return abs(off) >= 0.3 ? .angled : .front }
        return m.earCount == 1 ? .angled : .front
    }
}

// MARK: Profiles (one per desk setup)

/// Calibrations for one desk setup (e.g. "MacBook + Studio Display"). Holds up to three baselines, one per
/// direction you look in, so glancing at the laptop screen in a side setup still has a reference.
public struct PostureProfile: Codable, Equatable {
    public var setupKey: String
    public var name: String
    public var baselines: [PostureBaseline]

    public static let maxBaselines = 3
    /// A new calibration within this many degrees of an existing one replaces it.
    public static let sameDirection: Double = 15

    public init(setupKey: String, name: String, baselines: [PostureBaseline] = []) {
        self.setupKey = setupKey
        self.name = name
        self.baselines = baselines
    }

    public mutating func add(_ b: PostureBaseline) {
        // Calibrations without a lid angle can't follow the lid: once there's one with it, they go.
        if b.lid != nil { baselines.removeAll { $0.lid == nil } }
        if let yaw = b.metrics.yaw,
           let i = baselines.firstIndex(where: { $0.metrics.yaw.map { abs($0 - yaw) <= Self.sameDirection } ?? false }) {
            baselines[i] = b
        } else if b.metrics.yaw == nil {
            baselines.removeAll { $0.metrics.yaw == nil }
            baselines.append(b)
        } else {
            baselines.append(b)
        }
        if baselines.count > Self.maxBaselines {
            baselines.sort { $0.createdAt < $1.createdAt }
            baselines.removeFirst(baselines.count - Self.maxBaselines)
        }
    }
}

public struct PostureProfiles: Codable, Equatable {
    public var profiles: [PostureProfile] = []
    public init() {}

    public func profile(for key: String) -> PostureProfile? { profiles.first { $0.setupKey == key } }

    public mutating func add(_ b: PostureBaseline, setupKey: String, name: String) {
        if let i = profiles.firstIndex(where: { $0.setupKey == setupKey }) {
            profiles[i].name = name
            profiles[i].add(b)
        } else {
            var p = PostureProfile(setupKey: setupKey, name: name)
            p.add(b)
            profiles.append(p)
        }
    }
}

// MARK: Helpers

extension Array where Element == Double {
    var mean: Double { isEmpty ? 0 : reduce(0, +) / Double(count) }
    var median: Double? {
        guard !isEmpty else { return nil }
        let s = sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
