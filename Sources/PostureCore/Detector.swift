import Foundation

public enum PostureIssue: String, Codable, CaseIterable {
    case leaningIn, slouching, headForward, headDown, leaningSideways

    public var title: String {
        switch self {
        case .leaningIn: return "You're leaning in"
        case .slouching: return "You're slouching"
        case .headForward: return "Your head is pushed forward"
        case .headDown: return "Your head is tilted down"
        case .leaningSideways: return "You're leaning to one side"
        }
    }

    public var advice: String {
        switch self {
        case .leaningIn: return "Sit back. If the text is small, press ⌘+ to zoom in"
        case .slouching: return "Sit up tall, shoulders back"
        case .headForward: return "Bring your head back over your shoulders"
        case .headDown: return "Lift your chin and your screen"
        case .leaningSideways: return "Sit evenly on both hips"
        }
    }

    /// Short name for settings and menus.
    public var name: String {
        switch self {
        case .leaningIn: return "Leaning in"
        case .slouching: return "Slouching"
        case .headForward: return "Head forward"
        case .headDown: return "Head down"
        case .leaningSideways: return "Leaning sideways"
        }
    }

    /// Checks that only make sense for one camera view.
    public func applies(to view: CameraView) -> Bool {
        switch self {
        case .headForward: return view == .angled          // straight on, this shows up as leaning in
        case .leaningSideways: return view == .front       // from the side, a tilt is mostly perspective
        default: return true
        }
    }
}

public enum PostureSensitivity: String, Codable, CaseIterable {
    case gentle, normal, strict

    /// Multiplies every threshold.
    public var factor: Double {
        switch self {
        case .gentle: return 1.4
        case .normal: return 1
        case .strict: return 0.7
        }
    }
}

/// How far from your calibrated posture counts as a problem. Distances are in face heights.
public struct PostureThresholds {
    /// Face this much bigger than at calibration (you moved closer). In real work logs, faces at a
    /// normal working distance were 10–20% bigger than at calibration, at times 30%; reading up close
    /// made them 30–65% bigger.
    public var closerRatio = 0.25
    /// Side view: head moved this far toward the screen.
    public var headShift = 0.5
    /// Head this much lower in the frame.
    public var headDrop = 0.35
    /// Gap between head and shoulders this much smaller (fraction).
    public var neckShrink = 0.22
    /// Side view: head this much further in front of the shoulders.
    public var headForward = 0.18
    /// Degrees of extra downward head tilt.
    public var headDown = 20.0
    public var shoulderTilt = 0.07
    public var roll = 10.0
    /// Head moved this far sideways (straight-on view).
    public var headSideShift = 0.3
    /// A problem clears once it falls below this fraction of its threshold.
    public var exitFraction = 0.6
    /// Facing this many degrees away from a calibration, the calibration doesn't apply.
    public var notComparableYaw = 20.0
    /// ...unless your face also moved this far across the frame (face heights): then you leaned,
    /// and the camera simply sees you from a new angle.
    public var leanNotTurn = 0.6
    /// Vision's pitch sign: +1 if a larger pitch means looking further down.
    public var pitchDownSign = 1.0

    public init() {}

    public func scaled(by s: PostureSensitivity) -> PostureThresholds {
        var t = self
        let f = s.factor
        t.closerRatio *= f
        t.headShift *= f
        t.headDrop *= f
        t.neckShrink *= f
        t.headForward *= f
        t.headDown *= f
        t.shoulderTilt *= f
        t.roll *= f
        t.headSideShift *= f
        return t
    }
}

// MARK: Scoring

public enum PostureScoring {
    /// True if `m` can be compared with `b`: you face about the same way as when calibrating.
    public static func comparable(_ m: PostureMetrics, _ b: PostureBaseline, _ t: PostureThresholds) -> Bool {
        if let y = m.yaw, let by = b.metrics.yaw, abs(y - by) > t.notComparableYaw,
           abs(m.headX - b.metrics.headX) / b.metrics.faceSize < t.leanNotTurn { return false }
        if b.facing != 0, let off = m.noseOffset, abs(off) > 0.15, (off > 0 ? 1.0 : -1.0) != b.facing { return false }
        return true
    }

    /// The calibration that fits `m` best: the closest face direction, else the newest.
    public static func bestBaseline(_ m: PostureMetrics, _ baselines: [PostureBaseline], _ t: PostureThresholds) -> Int? {
        let fits = baselines.indices.filter { comparable(m, baselines[$0], t) }
        if let yaw = m.yaw {
            let withYaw = fits.filter { baselines[$0].metrics.yaw != nil }
            if let best = withYaw.min(by: { abs(baselines[$0].metrics.yaw! - yaw) < abs(baselines[$1].metrics.yaw! - yaw) }) {
                return best
            }
        }
        return fits.max { baselines[$0].createdAt < baselines[$1].createdAt }
    }

    /// How much bigger Vision's face box gets from turning alone. Vision draws a larger box for a
    /// face turned toward the camera than for one seen from the side: in real recordings the box
    /// grew by about the square root of the change in cos(yaw) (turning from 43° to 15° looked
    /// like leaning in by 15%). Dividing it out keeps glances across a wide monitor from counting.
    public static func turnFactor(_ yaw: Double?, from baseYaw: Double?) -> Double {
        guard let yaw, let baseYaw else { return 1 }
        func c(_ d: Double) -> Double { max(cos(80 * .pi / 180), cos(min(abs(d), 90) * .pi / 180)) }
        return min(1.4, max(0.7, (c(yaw) / c(baseYaw)).squareRoot()))
    }

    /// The points among `sides` seen both now and at calibration, averaged. Comparing the same
    /// points keeps a frame where Vision misses one shoulder from looking like a big move.
    static func matched(_ m: PostureMetrics, _ b: PostureMetrics,
                        _ sides: [KeyPath<PostureMetrics, P2?>]) -> (now: P2, base: P2)? {
        let pairs = sides.compactMap { k -> (P2, P2)? in
            guard let a = m[keyPath: k], let c = b[keyPath: k] else { return nil }
            return (a, c)
        }
        guard !pairs.isEmpty else { return nil }
        let n = Double(pairs.count)
        return (P2(pairs.map(\.0.x).reduce(0, +) / n, pairs.map(\.0.y).reduce(0, +) / n),
                P2(pairs.map(\.1.x).reduce(0, +) / n, pairs.map(\.1.y).reduce(0, +) / n))
    }

    static func ears(_ m: PostureMetrics, _ b: PostureMetrics) -> (now: P2, base: P2)? {
        matched(m, b, [\.leftEar, \.rightEar])
    }

    static func shoulders(_ m: PostureMetrics, _ b: PostureMetrics) -> (now: P2, base: P2)? {
        matched(m, b, [\.leftShoulder, \.rightShoulder])
    }

    /// Each problem's size relative to its threshold: 1 means exactly at the threshold.
    public static func scores(_ m: PostureMetrics, vs b: PostureBaseline, _ t: PostureThresholds) -> [PostureIssue: Double] {
        let bm = b.metrics
        var m = m
        // Shoulders found one way aren't compared with shoulders found the other: judge from the head.
        if (m.outlineShoulders ?? false) != (bm.outlineShoulders ?? false) { m.forgetShoulders() }
        let u = bm.faceSize
        let sideways = b.view == .angled && b.facing != 0
        // From the side, forward movement shows up shortened by the sine of the viewing angle.
        let foreshortening = max(0.4, bm.yaw.map { sin(abs($0) * .pi / 180) } ?? 0.7)
        // Face size with the effect of turning taken out: this is what changes with distance.
        let size = m.faceSize / turnFactor(m.yaw, from: bm.yaw)
        var out: [PostureIssue: Double] = [:]

        var closer = (size / u - 1) / t.closerRatio
        if sideways { closer = max(closer, (m.headX - bm.headX) * b.facing / u / foreshortening / t.headShift) }
        out[.leaningIn] = closer

        let drop = (bm.headY - m.headY) / u / t.headDrop
        let ear = ears(m, bm)
        let head = ear.map { ($0.now.y, $0.base.y) } ?? (m.headY, bm.headY)
        if bm.shoulderY != nil, (bm.earY ?? bm.headY) - bm.shoulderY! > 0.3 * u {
            if let sh = shoulders(m, bm), head.1 - sh.base.y > 0.3 * u {
                let gap = (head.0 - sh.now.y) / size
                let bgap = (head.1 - sh.base.y) / u
                out[.slouching] = max(drop, (1 - gap / bgap) / t.neckShrink)
            } else if drop >= 1 {
                // Shoulders out of view: the head height alone is enough to say "slouching",
                // but not enough to say "fine".
                out[.slouching] = drop
            }
        } else {
            out[.slouching] = drop
        }

        if b.view == .angled {
            if sideways, let sh = shoulders(m, bm) {
                let headX = ear.map { ($0.now.x, $0.base.x) } ?? (m.headX, bm.headX)
                let off = (headX.0 - sh.now.x) / size
                let boff = (headX.1 - sh.base.x) / u
                // Turning the head swings the ears forward or back of the shoulders too, so a
                // turned head has to come further forward to count (twice as far at 20°).
                var turn = 0.0
                if let y = m.yaw, let by = bm.yaw { turn = min(1, abs(y - by) / 20) }
                out[.headForward] = (off - boff) * b.facing / foreshortening / t.headForward / (1 + turn)
            }
        } else {
            // Leaning sideways tilts your head and shoulders and moves your head to one side. Needing
            // both keeps a noisy tilt reading, or a chair moved a little to the side, from counting alone.
            var tilt = 0.0
            if let st = m.shoulderTilt, let bt = bm.shoulderTilt { tilt = abs(st - bt) / t.shoulderTilt }
            if let r = m.roll, let br = bm.roll { tilt = max(tilt, abs(r - br) / t.roll) }
            let shift = abs(m.headX - bm.headX) / u / t.headSideShift
            out[.leaningSideways] = (tilt + shift) / 2
        }

        if let p = m.pitch, let bp = bm.pitch { out[.headDown] = (p - bp) * t.pitchDownSign / t.headDown }
        return out
    }
}

// MARK: Detector (per camera frame)

public enum PostureStatus: Equatable {
    case good
    case bad(PostureIssue)
    /// Nobody in front of the camera.
    case noPerson
    /// You face a way no calibration covers (e.g. looking at the other screen).
    case notComparable
    case notCalibrated
}

public struct PostureReading: Equatable {
    public var status: PostureStatus
    /// Smoothed scores; 1 = at the threshold.
    public var scores: [PostureIssue: Double] = [:]
    /// Problems that have lasted long enough to count, worst first.
    public var confirmed: [PostureIssue] = []
    /// The checks that ran: turned on and suited to the camera view.
    public var checks: [PostureIssue] = []

    public func isOver(_ issue: PostureIssue) -> Bool { (scores[issue] ?? 0) >= 1 }

    /// The problem to name now: the one a notice names if it's over its limit, else the one
    /// furthest over. Nil when every check is under its limit.
    public var worstOver: PostureIssue? {
        let over = checks.filter(isOver)
        return confirmed.first(where: over.contains) ?? over.max { scores[$0]! < scores[$1]! }
    }
}

/// Turns camera frames into "good" or "bad because …". A problem has to last `confirmAfter`
/// seconds to count and clears after `clearAfter` seconds below its exit level.
public final class PostureDetector {
    public var thresholds: PostureThresholds
    public var enabled: Set<PostureIssue>
    public var baselines: [PostureBaseline] { didSet { reset() } }

    /// Median over this many frames.
    public static let smoothing = 5
    public static let confirmAfter: TimeInterval = 10
    public static let clearAfter: TimeInterval = 2
    /// A frame without a usable face (a glitch, a quick glance away) is bridged for this long.
    public static let gapTolerance: TimeInterval = 3

    private struct IssueState {
        var pendingSince: Date?
        var confirmed = false
        var belowSince: Date?
    }

    private var history: [[PostureIssue: Double]] = []
    private var lastBaseline: Int?
    private var states: [PostureIssue: IssueState] = [:]
    private var last: (at: Date, reading: PostureReading)?
    /// When each issue last had a measurement (some need shoulders or ears in view).
    private var measuredAt: [PostureIssue: Date] = [:]

    public init(baselines: [PostureBaseline], thresholds: PostureThresholds = PostureThresholds(),
                enabled: Set<PostureIssue> = Set(PostureIssue.allCases)) {
        self.baselines = baselines
        self.thresholds = thresholds
        self.enabled = enabled
    }

    public func reset() {
        history = []
        lastBaseline = nil
        states = [:]
        last = nil
        measuredAt = [:]
    }

    public func add(_ frame: PoseFrame?, at now: Date) -> PostureReading {
        guard !baselines.isEmpty else { reset(); return PostureReading(status: .notCalibrated) }
        guard let frame, var m = try? PostureMetrics(frame) else { return gap(.noPerson, now) }
        guard let i = PostureScoring.bestBaseline(m, baselines, thresholds) else { return gap(.notComparable, now) }
        let b = baselines[i]
        // The lid has moved since this calibration: measure the frame as the camera saw you then.
        m = (try? PostureMetrics(LidTilt.corrected(frame, to: b, pitchDownSign: thresholds.pitchDownSign))) ?? m
        let checks = PostureIssue.allCases.filter { enabled.contains($0) && $0.applies(to: b.view) }
        let raw = PostureScoring.scores(m, vs: b, thresholds).filter { checks.contains($0.key) }
        // Scores against another calibration (you now face the other screen) don't mix with these.
        if i != lastBaseline { history = [] }
        lastBaseline = i
        history.append(raw)
        if history.count > Self.smoothing { history.removeFirst(history.count - Self.smoothing) }

        var smoothed: [PostureIssue: Double] = [:]
        for issue in raw.keys {
            smoothed[issue] = history.compactMap { $0[issue] }.median
        }

        for issue in PostureIssue.allCases {
            var st = states[issue] ?? IssueState()
            // Not measurable in this frame (e.g. shoulder out of view): keep the state for a short
            // while instead of reading it as "fine", then drop it.
            guard let s = raw[issue].flatMap({ _ in smoothed[issue] }) else {
                if let at = measuredAt[issue], now.timeIntervalSince(at) > Self.gapTolerance { states[issue] = nil }
                continue
            }
            measuredAt[issue] = now
            if st.confirmed {
                if s < thresholds.exitFraction {
                    st.belowSince = st.belowSince ?? now
                    if now.timeIntervalSince(st.belowSince!) >= Self.clearAfter { st = IssueState() }
                } else {
                    st.belowSince = nil
                }
            } else if s >= 1 {
                st.pendingSince = st.pendingSince ?? now
                if now.timeIntervalSince(st.pendingSince!) >= Self.confirmAfter { st.confirmed = true }
            } else if s < thresholds.exitFraction {
                st.pendingSince = nil
            }
            states[issue] = st
        }

        var confirmed = PostureIssue.allCases
            .filter { states[$0]?.confirmed == true }
            .sorted { (smoothed[$0] ?? 0) > (smoothed[$1] ?? 0) }
        // Keep naming the same problem while it lasts: two problems with similar scores would
        // otherwise swap places every few seconds and the notice with them.
        if case .bad(let shown)? = last?.reading.status, let k = confirmed.firstIndex(of: shown) {
            confirmed.insert(confirmed.remove(at: k), at: 0)
        }
        let reading = PostureReading(status: confirmed.first.map { .bad($0) } ?? .good, scores: smoothed,
                                     confirmed: confirmed, checks: checks)
        last = (now, reading)
        return reading
    }

    /// No usable frame: keep the last reading through a short gap, then start over.
    private func gap(_ status: PostureStatus, _ now: Date) -> PostureReading {
        if let last, now.timeIntervalSince(last.at) <= Self.gapTolerance { return last.reading }
        reset()
        return PostureReading(status: status)
    }
}
