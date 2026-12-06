import AppKit
import Combine
import os
import PostureCore

/// Runs the checks: turns the camera on while you're at the Mac, feeds its frames to the detector,
/// ticks the coach once a second and shows its notice. Lives on the main thread.
final class Checker: ObservableObject {
    enum State: Equatable {
        case needsAccess
        case denied
        case unavailable(String)
        case notCalibrated
        /// Not checking, and why.
        case held(String)
        case starting
        case watching(PostureStatus)
    }

    /// No keyboard or mouse for this long means you're away.
    static let awayAfter: TimeInterval = 3 * 60
    static let notNowMinutes: Double = 30
    /// The camera goes on this long after a hold ends, and off this long into one, so brief
    /// flickers don't switch it.
    static let startDelay: TimeInterval = 5
    static let stopDelay: TimeInterval = 3

    @Published private(set) var state = State.starting
    private(set) var setup = DisplaySetup.current()
    private(set) var profiles = PostureStore.standard.loadProfiles()
    private(set) var sensitivity = PostureSensitivity.normal
    private(set) var pausedUntil: Date?
    @Published private(set) var lastReading: (at: Date, reading: PostureReading)?
    let camera = PostureCamera()
    let detector = PostureDetector(baselines: [])
    /// Sees every analysed frame while the calibration window is open.
    var frameObserver: ((PoseFrame?) -> Void)?
    /// While the live window is on screen the camera stays on, even when the checks are held.
    var showingPicture = false
    var onOpenCalibration: () -> Void = {}

    private let coach = PostureCoach()
    private let notice = NoticePanel()
    private let hasCamera = PostureCamera.builtIn != nil
    private let lid = LidSensor()
    private let logger = Logger(subsystem: "local.posture", category: "checks")
    private var heldSince: Date?
    private var clearSince: Date?
    private var promptedSetups: Set<String> = []
    private var cameraError: String?
    private var windowOpen = false
    private var lastSetupCheck = Date.distantPast
    /// A log of normal work, for tuning (`posture://log`).
    private var workLog: PostureRecording?
    private var workLogEnd = Date.distantPast

    init(preferences: Preferences) {
        apply(preferences)
        camera.onFrame = { [weak self] frame, t in self?.received(frame, at: t) }
        camera.onError = { [weak self] message in
            self?.cameraError = message
            self?.log("camera error: \(message)")
        }
        notice.onCalibrate = { [weak self] in
            self?.notice.hide()
            self?.onOpenCalibration()
        }
        notice.onNotNow = { [weak self] in self?.notNow() }
        loadProfile()
        log("lid angle: \(Self.describe(lid.angle))")
    }

    private static func describe(_ lid: Double?) -> String { lid.map { "\(Int($0))°" } ?? "not reported" }

    func apply(_ p: Preferences) {
        sensitivity = p.sensitivity
        detector.thresholds = PostureThresholds().scaled(by: p.sensitivity)
        detector.enabled = Set(PostureIssue.allCases).subtracting(p.disabledChecks)
    }

    /// At launch: the first time, with no calibration for this desk, opens the calibration window
    /// (which asks for the camera); otherwise asks for the camera if macOS hasn't yet.
    func start(firstLaunch: Bool) {
        if firstLaunch, detector.baselines.isEmpty {
            onOpenCalibration()
        } else if PostureCamera.authorization == .notDetermined {
            PostureCamera.requestAccess()
        }
    }

    // MARK: Pause

    var isPaused: Bool { pausedUntil != nil }

    func pause(until: Date = .distantFuture) {
        pausedUntil = until
        log("paused")
    }

    func resume() {
        pausedUntil = nil
        log("resumed")
    }

    /// "Not now" on a notice: no checks for 30 minutes. On a calibration prompt it just goes away.
    private func notNow() {
        if case .issue = notice.notice { pause(until: Date().addingTimeInterval(Self.notNowMinutes * 60)) }
        notice.hide()
    }

    // MARK: Once a second

    func tick(now: Date) {
        if let until = pausedUntil, now >= until { resume() }
        if workLog != nil, now >= workLogEnd { stopWorkLog() }
        if now.timeIntervalSince(lastSetupCheck) >= 2 {
            lastSetupCheck = now
            let old = setup
            setup = DisplaySetup.current()
            if setup.key != old.key {
                log("desk setup: \(setup.name)")
                stopWorkLog()           // a log belongs to one setup's calibrations
                loadProfile()
            }
        }
        coach.tick(now: now, input: update(now))
        if let issue = coach.notice {
            notice.show(.issue(issue))
        } else if case .issue = notice.notice {
            // Sat up: the notice turns into "That's better" for a moment. Gone for any other reason: hide.
            if coach.confirming { notice.show(.fixed) } else { notice.hide() }
        } else if notice.notice == .fixed, !coach.confirming {
            notice.hide()
        }
    }

    /// Decides whether to check, switches the camera on or off, and returns what the coach sees.
    private func update(_ now: Date) -> PostureInput {
        switch PostureCamera.authorization {
        case .notDetermined: state = .needsAccess; camera.stop(); return .held
        case .denied, .restricted: state = .denied; camera.stop(); return .held
        default: break
        }
        guard hasCamera else { state = .unavailable("no built-in camera"); return .held }
        if let e = cameraError { state = .unavailable(e); camera.stop(); return .held }
        if showingPicture { startCamera() }

        // The calibration window wants the camera whatever else is going on.
        if windowOpen {
            startCamera()
            state = freshStatus(now).map { .watching($0) } ?? .starting
            return .held
        }
        if let reason = holdReason {
            clearSince = nil
            heldSince = heldSince ?? now
            if now.timeIntervalSince(heldSince!) >= Self.stopDelay, !showingPicture { camera.stop() }
            state = .held(reason)
            return .held
        }
        heldSince = nil
        if detector.baselines.isEmpty {
            state = .notCalibrated
            if !showingPicture { camera.stop() }
            if notice.notice == nil, promptedSetups.insert(setup.key).inserted {
                notice.show(.calibrate(setup.name))
                notice.hide(after: 60)
            }
            return .held
        }
        clearSince = clearSince ?? now
        if now.timeIntervalSince(clearSince!) >= Self.startDelay { startCamera() }
        guard let status = freshStatus(now) else { state = .starting; return .unknown }
        state = .watching(status)
        return PostureInput(status)
    }

    /// Why checks are off right now, or nil if they should run.
    private var holdReason: String? {
        if let until = pausedUntil {
            if until == .distantFuture { return "Paused" }
            return "Paused until \(DateFormatter.localizedString(from: until, dateStyle: .none, timeStyle: .short))"
        }
        if setup.lidClosed { return "Not checking: lid closed" }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        if session?["CGSSessionScreenIsLocked"] as? Bool == true { return "Not checking: screen locked" }
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return "Not checking: screen asleep" }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if idle >= Self.awayAfter { return "Not checking: you're away" }
        return nil
    }

    /// The latest reading, if under 3 seconds old.
    private func freshStatus(_ now: Date) -> PostureStatus? {
        guard camera.isRunning, let last = lastReading, now.timeIntervalSince(last.at) <= 3 else { return nil }
        return last.reading.status
    }

    private func startCamera() {
        guard !camera.isRunning else { return }
        detector.reset()
        lastReading = nil
        camera.start()
    }

    private func received(_ frame: PoseFrame?, at t: Date) {
        var frame = frame
        frame?.lid = lid.angle
        frameObserver?(frame)
        lastReading = (t, detector.add(frame, at: t))
        if let start = workLog?.createdAt, !windowOpen {
            workLog?.frames.append(.init(t: t.timeIntervalSince(start), label: "work", frame: frame))
        }
    }

    // MARK: Calibration window

    func windowOpened() {
        windowOpen = true
        camera.interval = 0.2
        promptedSetups.insert(setup.key)
        if case .calibrate = notice.notice { notice.hide() }
        if PostureCamera.authorization == .authorized { startCamera() }
    }

    func windowClosed() {
        windowOpen = false
        frameObserver = nil
        camera.interval = 0.5
        camera.stop()
        clearSince = Date()     // checking resumes after the start delay
    }

    /// A test session samples the camera as often as the checks do.
    func setRecording(_ recording: Bool) {
        camera.interval = recording ? 0.5 : 0.2
    }

    func save(_ baseline: PostureBaseline) {
        profiles.add(baseline, setupKey: setup.key, name: setup.name)
        PostureStore.standard.save(profiles)
        loadProfile()
        log("calibrated \(setup.name): \(baseline.view.rawValue) view, lid \(Self.describe(baseline.lid))")
    }

    private func loadProfile() {
        detector.baselines = profiles.profile(for: setup.key)?.baselines ?? []
        lastReading = nil
    }

    // MARK: Work log

    func startWorkLog(minutes: Double) {
        stopWorkLog()
        workLog = PostureRecording(setupKey: setup.key, setupName: setup.name, createdAt: Date())
        workLogEnd = Date().addingTimeInterval(minutes * 60)
        log("work log started")
    }

    func stopWorkLog() {
        guard var rec = workLog else { return }
        workLog = nil
        rec.baselines = detector.baselines
        _ = try? PostureStore.standard.save(rec)
        log("work log saved")
    }

    // MARK: Status

    var statusLine: String {
        let s: String
        switch state {
        case .needsAccess: s = "Needs camera access"
        case .denied: s = "Camera access is off"
        case .unavailable(let why): s = "Unavailable: \(why)"
        case .notCalibrated: s = "Not calibrated for \(setup.name)"
        case .held(let why): s = why
        case .starting: s = "Checking…"
        case .watching(.good): s = "Posture good"
        case .watching(.bad(let issue)): s = issue.name
        case .watching(.notComparable): s = "Facing a way it wasn't calibrated for"
        case .watching: s = "No one in view"
        }
        return workLog == nil ? s : s + " · logging"
    }

    private func log(_ message: String) {
        logger.info("\(message, privacy: .public)")
    }
}
