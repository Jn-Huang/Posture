import Foundation

/// Camera frames as Vision measured them (never images), labelled with the pose you were asked to
/// hold in a guided test session, or "work" in a log of normal work. A work log also keeps the
/// calibrations that were in use.
public struct PostureRecording: Codable, Equatable {
    public struct Frame: Codable, Equatable {
        /// Seconds since the recording started.
        public var t: Double
        public var label: String
        public var frame: PoseFrame?
        public init(t: Double, label: String, frame: PoseFrame?) { self.t = t; self.label = label; self.frame = frame }
    }

    public var setupKey: String
    public var setupName: String
    public var createdAt: Date
    public var frames: [Frame] = []
    public var baselines: [PostureBaseline]?

    public init(setupKey: String, setupName: String, createdAt: Date, baselines: [PostureBaseline]? = nil) {
        self.setupKey = setupKey
        self.setupName = setupName
        self.createdAt = createdAt
        self.baselines = baselines
    }

    /// The poses of a guided session, in order, with how long each is held.
    public static let script: [(label: String, prompt: String, seconds: Double)] = [
        ("calibrate", "Sit upright at your usual distance, about an arm's length away, and look at the screen you use most. Hold still.", 6),
        ("good", "Keep sitting well. Work normally.", 15),
        ("slouch", "Now slouch, the way you do when you're tired.", 20),
        ("leanIn", "Lean in toward the screen, as if reading small text.", 20),
        ("headForward", "Sit up, but push your head forward, chin out.", 20),
        ("headDown", "Look down at your keyboard or your phone.", 20),
        ("leanLeft", "Lean to your left side.", 15),
        ("leanRight", "Lean to your right side.", 15),
        ("otherScreen", "Sit well, and look at your other screen if you have one.", 12),
        ("good", "Back to sitting well. Work normally.", 15),
        ("away", "Step out of view of the camera.", 8),
    ]
    /// Seconds between poses to change position (frames are labelled "transition").
    public static let transition: Double = 4

    /// What a pose should set off, or nil if it isn't scored.
    public static func expected(for label: String, view: CameraView) -> Set<PostureIssue>? {
        switch label {
        // From the side, leaning sideways and leaning forward both move your head across the
        // camera's view; one 2D view can't tell them apart, so sideways leans aren't scored there.
        case "leanLeft", "leanRight": return view == .angled ? nil : [.leaningSideways]
        case "good", "calibrate", "otherScreen": return []
        // These overlap in real life (a slouch pushes the head forward and toward the screen); what
        // matters is that bad posture is caught. The notice names the strongest one.
        case "slouch", "leanIn", "headForward": return [.slouching, .leaningIn, .headForward]
        case "headDown": return [.headDown]
        default: return nil
        }
    }
}

/// Replays a guided session: calibrates on its first pose, then checks what each pose set off.
public enum PostureEvaluation {
    public struct Row {
        public var label: String
        public var expected: Set<PostureIssue>?
        public var frames = 0
        public var noPerson = 0
        public var notComparable = 0
        /// Frames where an expected issue was over its threshold (for good poses: where none was).
        public var hits = 0
        /// Issues confirmed (lasting 10 s) by the end of the pose.
        public var confirmed: Set<PostureIssue> = []

        /// For good poses: nothing was confirmed. Otherwise: an expected issue was.
        public var caught: Bool? {
            expected.map { $0.isEmpty ? confirmed.isEmpty : !confirmed.isDisjoint(with: $0) }
        }

        public var score: Double {
            let measured = frames - noPerson - notComparable
            return measured > 0 ? Double(hits) / Double(measured) : 0
        }
    }

    public static func run(_ rec: PostureRecording, sensitivity: PostureSensitivity = .normal) throws
        -> (baseline: PostureBaseline, rows: [Row]) {
        let baseline = try PostureBaseline.calibrate(rec.frames.filter { $0.label == "calibrate" }.compactMap(\.frame),
                                                     at: rec.createdAt)
        let detector = PostureDetector(baselines: [baseline], thresholds: PostureThresholds().scaled(by: sensitivity))
        var rows: [Row] = []
        for f in rec.frames {
            let reading = detector.add(f.frame, at: rec.createdAt.addingTimeInterval(f.t))
            if rows.last?.label != f.label {
                rows.append(Row(label: f.label, expected: PostureRecording.expected(for: f.label, view: baseline.view)))
                if f.label != "transition" { detector.reset() }
            }
            var row = rows.removeLast()
            row.frames += 1
            switch reading.status {
            case .noPerson: row.noPerson += 1
            case .notComparable: row.notComparable += 1
            default:
                let over = Set(reading.scores.filter { $0.value >= 1 }.keys)
                if let exp = row.expected, exp.isEmpty ? over.isEmpty : !over.isDisjoint(with: exp) { row.hits += 1 }
            }
            row.confirmed = Set(reading.confirmed)
            rows.append(row)
        }
        return (baseline, rows.filter { $0.label != "transition" })
    }

    public static func report(_ r: (baseline: PostureBaseline, rows: [Row])) -> String {
        func line(_ cells: [String]) -> String {
            zip(cells, [13, 8, 6, 9, 11, 0]).map { $0.padding(toLength: max($1, $0.count), withPad: " ", startingAt: 0) }.joined() + "\n"
        }
        var s = "Calibrated: \(r.baseline.view.rawValue) view, yaw \(r.baseline.metrics.yaw.map { String(Int($0)) } ?? "-")\n"
        s += line(["pose", "caught", "ok", "no face", "other way", "confirmed"])
        for row in r.rows {
            s += line([row.label, row.caught.map { $0 ? "yes" : "NO" } ?? "-",
                       row.caught == nil ? "-" : "\(Int((row.score * 100).rounded()))%",
                       String(row.noPerson), String(row.notComparable), row.confirmed.map(\.rawValue).sorted().joined(separator: ", ")])
        }
        return s
    }
}

/// Replays a work log through the detector and the coach the way the app runs them (frames as they
/// came, the coach once a second), to see what you'd have been told.
public enum PostureWorkReplay {
    public struct Result {
        public var seconds = 0, good = 0, poor = 0
        public var notices: [(t: Double, issue: PostureIssue)] = []
    }

    /// Nil if `rec` isn't a work log.
    public static func run(_ rec: PostureRecording, sensitivity: PostureSensitivity = .normal) -> Result? {
        guard let baselines = rec.baselines, !baselines.isEmpty, let end = rec.frames.map(\.t).max() else { return nil }
        let detector = PostureDetector(baselines: baselines, thresholds: PostureThresholds().scaled(by: sensitivity))
        let coach = PostureCoach()
        var r = Result()
        var frames = rec.frames[...]
        var last: (t: Double, status: PostureStatus)?
        var second = 0.0
        while second <= end {
            while let f = frames.first, f.t <= second {
                frames.removeFirst()
                last = (f.t, detector.add(f.frame, at: rec.createdAt.addingTimeInterval(f.t)).status)
            }
            // As in the app: a reading counts for 3 s; with none, the camera was off and checks held.
            let input = last.map { second - $0.t <= 3 ? PostureInput($0.status) : .held } ?? .held
            if input == .good { r.good += 1 } else if case .bad = input { r.poor += 1 }
            let before = coach.notice
            coach.tick(now: rec.createdAt.addingTimeInterval(second), input: input)
            if let issue = coach.notice, issue != before { r.notices.append((second, issue)) }
            r.seconds += 1
            second += 1
        }
        return r
    }

    public static func report(_ r: Result) -> String {
        func pct(_ n: Int) -> String { "\(Int((Double(n) * 100 / Double(max(1, r.seconds))).rounded()))%" }
        let notices = r.notices.map { String(format: "%d:%02d %@", Int($0.t) / 60, Int($0.t) % 60, $0.issue.rawValue) }
        return "\(r.seconds / 60) min: good \(pct(r.good)), poor \(pct(r.poor)), not judged \(pct(r.seconds - r.good - r.poor))\n"
            + "Notices: " + (notices.isEmpty ? "none" : notices.joined(separator: ", "))
    }
}
