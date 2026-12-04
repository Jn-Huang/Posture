import AVFoundation
import Vision
import PostureCore

/// Runs the Mac's built-in camera and turns frames into `PoseFrame`s with Apple's Vision framework,
/// on this Mac. Frames are analysed in memory and dropped; nothing is saved or sent anywhere.
final class PostureCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    /// Seconds between analysed frames (other frames are dropped unread).
    var interval: TimeInterval {
        get { queue.sync { analysisInterval } }
        set { queue.async { self.analysisInterval = newValue } }
    }
    /// Called on the main thread with each analysed frame (nil: nobody found).
    var onFrame: ((PoseFrame?, Date) -> Void)?
    var onError: ((String) -> Void)?
    private(set) var isRunning = false

    private let queue = DispatchQueue(label: "local.posture.camera", qos: .utility)
    private var analysisInterval: TimeInterval = 0.5
    private var lastAnalysis = Date.distantPast
    private var device: AVCaptureDevice?

    static var authorization: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .video) }

    static func requestAccess(_ done: @escaping () -> Void = {}) {
        AVCaptureDevice.requestAccess(for: .video) { _ in DispatchQueue.main.async(execute: done) }
    }

    /// The Mac's own camera; never an iPhone (Continuity Camera) or an external webcam.
    static var builtIn: AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices.first
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        queue.async { [self] in
            if device == nil { configure() }
            guard let device else {
                DispatchQueue.main.async { self.isRunning = false }
                return
            }
            session.startRunning()
            // Fewer frames from the camera use less power; only two a second are analysed anyway.
            if let slowest = device.activeFormat.videoSupportedFrameRateRanges.min(by: { $0.minFrameRate < $1.minFrameRate }),
               (try? device.lockForConfiguration()) != nil {
                device.activeVideoMinFrameDuration = slowest.maxFrameDuration
                device.activeVideoMaxFrameDuration = slowest.maxFrameDuration
                device.unlockForConfiguration()
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        queue.async { self.session.stopRunning() }
    }

    private func configure() {
        guard let camera = Self.builtIn, let input = try? AVCaptureDeviceInput(device: camera) else { return fail("Couldn't open the camera.") }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        session.sessionPreset = session.canSetSessionPreset(.vga640x480) ? .vga640x480 : .medium
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            return fail("Couldn't use the camera.")
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
        device = camera
    }

    private func fail(_ message: String) {
        DispatchQueue.main.async { self.onError?(message) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(lastAnalysis) >= analysisInterval, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastAnalysis = now
        let frame = Self.analyze(pixels)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunning else { return }
            self.onFrame?(frame, now)
        }
    }

    /// Vision's face rectangle (with its angles) and, from 2D body pose, head and shoulder points.
    /// Points are in frame heights (see `P2`).
    static func analyze(_ pixels: CVPixelBuffer) -> PoseFrame? {
        let aspect = Double(CVPixelBufferGetWidth(pixels)) / Double(max(1, CVPixelBufferGetHeight(pixels)))
        let faces = VNDetectFaceRectanglesRequest()
        faces.revision = VNDetectFaceRectanglesRequestRevision3
        let body = VNDetectHumanBodyPoseRequest()
        guard (try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform([faces, body])) != nil,
              // The largest face is the person at the computer.
              let face = faces.results?.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height })
        else { return nil }

        var f = PoseFrame()
        let box = face.boundingBox
        f.face = FaceBox(cx: box.midX * aspect, cy: box.midY, w: box.width * aspect, h: box.height)
        f.yaw = face.yaw.map { $0.doubleValue * 180 / .pi }
        f.pitch = face.pitch.map { $0.doubleValue * 180 / .pi }
        f.roll = face.roll.map { $0.doubleValue * 180 / .pi }

        // The body whose nose is closest to that face.
        func noseDistance(_ o: VNHumanBodyPoseObservation) -> Double {
            guard let n = try? o.recognizedPoint(.nose), n.confidence > 0 else { return .greatestFiniteMagnitude }
            return hypot(n.location.x - box.midX, n.location.y - box.midY)
        }
        guard let pose = body.results?.min(by: { noseDistance($0) < noseDistance($1) }) else { return f }
        func point(_ joint: VNHumanBodyPoseObservation.JointName) -> P2? {
            guard let p = try? pose.recognizedPoint(joint), p.confidence >= 0.3 else { return nil }
            return P2(p.location.x * aspect, p.location.y)
        }
        f.nose = point(.nose)
        f.leftEye = point(.leftEye)
        f.rightEye = point(.rightEye)
        f.leftEar = point(.leftEar)
        f.rightEar = point(.rightEar)
        f.leftShoulder = point(.leftShoulder)
        f.rightShoulder = point(.rightShoulder)
        return f
    }
}
