import AppKit
import AVFoundation
import SwiftUI
import PostureCore

/// The calibration window: a live camera picture, Calibrate and Add Another Screen. It also runs
/// the guided test session (`posture://record`).
final class CalibrationModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case countdown(Int)
        case collecting(Double)
        case calibrated(String, warnings: [String])
        case failed(String)
        case recording(prompt: String, remaining: Int, preparing: Bool)
        case recorded([String], URL)
    }

    @Published var phase = Phase.idle
    @Published var live = ""
    @Published var summary = ""
    @Published var access = PostureCamera.authorization

    let checker: Checker
    private var timer: Timer?
    private var collected: [PoseFrame]?
    private var recording: PostureRecording?
    private var plan: [(label: String, prompt: String, end: Double)] = []
    private var step = -1
    private let speech = AVSpeechSynthesizer()
    static let seconds = 5.0

    init(checker: Checker) {
        self.checker = checker
        checker.frameObserver = { [weak self] in self?.received($0) }
        refresh()
    }

    func refresh() {
        access = PostureCamera.authorization
        let views = (checker.profiles.profile(for: checker.setup.key)?.baselines ?? []).map(Self.describe)
        summary = "\(checker.setup.name): " + (views.isEmpty ? "not calibrated yet" : "calibrated " + views.joined(separator: " and "))
    }

    private static func describe(_ b: PostureBaseline) -> String {
        b.view == .front ? "straight on" : "from the side (\(Int(abs(b.metrics.yaw ?? 0)))°)"
    }

    private func received(_ frame: PoseFrame?) {
        live = Self.liveLine(frame, checker)
        if let frame { collected?.append(frame) }
        if let start = recording?.createdAt {
            let t = Date().timeIntervalSince(start)
            recording?.frames.append(.init(t: t, label: plan.first { t < $0.end }?.label ?? "transition", frame: frame))
        }
    }

    /// One line about what the camera sees right now.
    private static func liveLine(_ frame: PoseFrame?, _ checker: Checker) -> String {
        guard let f = frame, let m = try? PostureMetrics(f) else { return "No face in view" }
        var parts = ["Face ✓", m.shoulderCount == 1 ? "1 shoulder" : "\(m.shoulderCount) shoulders"]
        if let status = checker.lastReading?.reading.status, !checker.detector.baselines.isEmpty {
            switch status {
            case .good: parts.append("posture good")
            case .bad(let issue): parts.append(issue.name.lowercased())
            case .notComparable: parts.append("facing a new way")
            default: break
            }
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Calibration

    func calibrate() {
        stop()
        speak("Sit upright at your usual distance, about an arm's length away, and look at the screen you use most.")
        let start = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let t = Date().timeIntervalSince(start) - 3
            if t < 0 {
                phase = .countdown(Int(-t.rounded(.down)))
            } else if t < Self.seconds {
                if collected == nil { collected = [] }
                phase = .collecting(t / Self.seconds)
            } else {
                finishCalibration()
            }
        }
    }

    private func finishCalibration() {
        let frames = collected ?? []
        stop()
        do {
            let b = try PostureBaseline.calibrate(frames, at: Date())
            checker.save(b)
            phase = .calibrated("Calibrated for \(checker.setup.name): the camera sees you \(Self.describe(b)).",
                                warnings: b.warnings.map(\.message))
            speak("Done.")
        } catch PostureError.movedTooMuch {
            phase = .failed("You moved during calibration. Hold still for \(Int(Self.seconds)) seconds and try again.")
        } catch {
            phase = .failed("Couldn't see your face clearly. Make sure it's in view and lit, then try again.")
        }
        refresh()
    }

    // MARK: Guided test session

    func record() {
        stop()
        var t = 0.0
        plan = PostureRecording.script.flatMap { s -> [(label: String, prompt: String, end: Double)] in
            t += PostureRecording.transition
            let transition = (label: "transition", prompt: s.prompt, end: t)
            t += s.seconds
            return [transition, (s.label, s.prompt, t)]
        }
        step = -1
        checker.setRecording(true)
        recording = PostureRecording(setupKey: checker.setup.key, setupName: checker.setup.name, createdAt: Date())
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.advanceRecording() }
    }

    private func advanceRecording() {
        guard let start = recording?.createdAt else { return }
        let t = Date().timeIntervalSince(start)
        guard let i = plan.firstIndex(where: { t < $0.end }) else {
            finishRecording()
            return
        }
        let preparing = plan[i].label == "transition"
        if i != step, preparing { speak(plan[i].prompt) }
        step = i
        phase = .recording(prompt: plan[i].prompt, remaining: Int((plan[i].end - t).rounded(.up)), preparing: preparing)
    }

    private func finishRecording() {
        guard let rec = recording else { return }
        stop()
        guard let url = try? PostureStore.standard.save(rec) else {
            phase = .failed("Couldn't save the recording.")
            return
        }
        let rows = (try? PostureEvaluation.run(rec, sensitivity: checker.sensitivity).rows) ?? []
        phase = .recorded(rows.compactMap { r in r.caught.map { "\($0 ? "✓" : "✗")  \(r.label): \(Int(r.score * 100))% of frames" } }, url)
        speak("Done. Thank you.")
    }

    /// Stops a calibration or a test session (a test session cut short is not kept).
    func stop() {
        timer?.invalidate()
        timer = nil
        collected = nil
        if recording != nil {
            recording = nil
            checker.setRecording(false)
            phase = .idle
        }
        speech.stopSpeaking(at: .immediate)
    }

    private func speak(_ text: String) {
        speech.stopSpeaking(at: .immediate)
        speech.speak(AVSpeechUtterance(string: text))
    }
}

struct CalibrationView: View {
    @ObservedObject var m: CalibrationModel
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                if m.access == .authorized { CameraPreview(session: m.checker.camera.session) } else { Color.black }
                switch m.phase {
                case .countdown(let n):
                    Text("\(n)").font(.system(size: 96, weight: .bold, design: .rounded)).foregroundStyle(.white).shadow(radius: 6)
                case .recording(let prompt, let remaining, let preparing):
                    VStack(spacing: 4) {
                        Text(preparing ? "Next: \(prompt)" : prompt).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                        Text(preparing ? "Starts in \(remaining) s" : "Hold for \(remaining) s").font(.callout).monospacedDigit()
                    }
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(12)
                default:
                    EmptyView()
                }
            }
            .frame(width: 480, height: 360)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(m.live).font(.callout).foregroundStyle(.secondary)
            Divider()
            controls
        }
        .padding(20)
        .frame(width: 520)
    }

    @ViewBuilder private var controls: some View {
        switch m.access {
        case .notDetermined:
            Button("Allow Camera Access…") { PostureCamera.requestAccess { [m] in m.refresh(); m.checker.windowOpened() } }
        case .denied, .restricted:
            Text("Turn on Posture under Privacy & Security › Camera, then reopen this window.")
            Button("Open Privacy & Security Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
            }
        default:
            phaseControls
        }
    }

    @ViewBuilder private var phaseControls: some View {
        switch m.phase {
        case .idle:
            Text(m.summary)
            Text("Sit upright at your usual distance, about an arm's length away, look at the screen you use most, and press Calibrate.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Calibrate", action: m.calibrate).keyboardShortcut(.defaultAction)
                Spacer()
                Button("Close", action: close)
            }
        case .countdown:
            Text("Get ready: sit upright, an arm's length away, and look at your main screen.")
        case .collecting(let progress):
            Text("Hold still…")
            ProgressView(value: progress)
        case .calibrated(let message, let warnings):
            Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            ForEach(warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            HStack {
                Button("Calibrate Again", action: m.calibrate)
                Button("Add Another Screen", action: m.calibrate)
                    .help("Look at your other screen, then calibrate: both directions are kept for this desk setup.")
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Try Again", action: m.calibrate).keyboardShortcut(.defaultAction)
                Spacer()
                Button("Close", action: close)
            }
        case .recording:
            HStack {
                Text("Test session: follow the voice.")
                Spacer()
                Button("Stop", action: m.stop)
            }
        case .recorded(let lines, let url):
            Text("Test session saved").font(.headline)
            ForEach(lines, id: \.self) { Text($0).monospacedDigit() }
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// The whole live camera picture, mirrored like a mirror.
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> PreviewView { PreviewView(session: session) }
    func updateNSView(_ view: PreviewView, context: Context) { view.needsLayout = true }

    final class PreviewView: NSView {
        private let preview: AVCaptureVideoPreviewLayer

        init(session: AVCaptureSession) {
            preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspect
            super.init(frame: .zero)
            layer = preview
            wantsLayer = true
        }

        required init?(coder: NSCoder) { fatalError() }

        // The camera's connection may appear after the view does, so mirror it once it's there.
        override func layout() {
            super.layout()
            if let c = preview.connection, c.isVideoMirroringSupported, !c.isVideoMirrored {
                c.automaticallyAdjustsVideoMirroring = false
                c.isVideoMirrored = true
            }
        }
    }
}

final class CalibrationWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var model: CalibrationModel?
    private let checker: Checker

    init(checker: Checker) {
        self.checker = checker
    }

    func show(record: Bool = false) {
        if window == nil {
            let model = CalibrationModel(checker: checker)
            let w = NSWindow(contentViewController: NSHostingController(rootView: CalibrationView(m: model) { [weak self] in self?.window?.close() }))
            w.title = "Calibrate Posture"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
            self.model = model
            checker.windowOpened()
            if PostureCamera.authorization == .notDetermined {
                PostureCamera.requestAccess { [weak self] in
                    self?.model?.refresh()
                    self?.checker.windowOpened()
                }
            }
        }
        model?.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if record, PostureCamera.authorization == .authorized { model?.record() }
    }

    func windowWillClose(_ notification: Notification) {
        model?.stop()
        checker.windowClosed()
        window = nil
        model = nil
    }
}
