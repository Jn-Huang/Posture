import AVFoundation
import CoreImage
import os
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
    private let output = AVCaptureVideoDataOutput()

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
            usePortrait(device)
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

    /// Where the camera has it, the 1328x1760 picture, scaled to 480x636 (see `P2.vision`). With the lid
    /// open wide, Vision finds no body in the 640x480 picture but does in this taller one, at the same CPU.
    private func usePortrait(_ device: AVCaptureDevice) {
        func format(_ w: Int32, _ h: Int32) -> AVCaptureDevice.Format? {
            device.formats.first {
                let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                return d.width == w && d.height == h
            }
        }
        guard format(1760, 1328) != nil, let portrait = format(1328, 1760), device.activeFormat != portrait,
              (try? device.lockForConfiguration()) != nil else { return }
        var settings = output.videoSettings ?? [:]
        settings[kCVPixelBufferWidthKey as String] = 480
        settings[kCVPixelBufferHeightKey as String] = 636
        output.videoSettings = settings
        device.activeFormat = portrait
        device.unlockForConfiguration()
        Logger(subsystem: "local.posture", category: "camera").info("picture: 1328x1760, scaled to 480x636")
    }

    private func configure() {
        guard let camera = Self.builtIn, let input = try? AVCaptureDeviceInput(device: camera) else { return fail("Couldn't open the camera.") }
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
        usePortrait(camera)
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

    /// Vision's face rectangle (with its angles), head points from 2D body pose, and the shoulders: from
    /// the person's outline with the camera in front of you, from body pose from the side. Points are in
    /// the units of `P2`.
    static func analyze(_ pixels: CVPixelBuffer) -> PoseFrame? {
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        // Never judged against a calibration: a picture of another shape, should the camera switch to one.
        guard P2.canPlace(width: width, height: height) else { return nil }
        func at(_ p: CGPoint) -> P2 { .vision(p.x, p.y, width: width, height: height) }
        let faces = VNDetectFaceRectanglesRequest()
        faces.revision = VNDetectFaceRectanglesRequestRevision3
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up)
        guard (try? handler.perform([faces])) != nil,
              // The largest face is the person at the computer.
              let face = faces.results?.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height })
        else { return nil }

        var f = PoseFrame()
        let box = face.boundingBox
        let low = at(box.origin), high = at(CGPoint(x: box.maxX, y: box.maxY))
        f.face = FaceBox(cx: (low.x + high.x) / 2, cy: (low.y + high.y) / 2, w: high.x - low.x, h: high.y - low.y)
        f.yaw = face.yaw.map { $0.doubleValue * 180 / .pi }
        f.pitch = face.pitch.map { $0.doubleValue * 180 / .pi }
        f.roll = face.roll.map { $0.doubleValue * 180 / .pi }

        let body = VNDetectHumanBodyPoseRequest()
        // Where a point body pose found is in the picture.
        var place: (CGPoint) -> CGPoint = { $0 }
        if abs(f.yaw ?? 0) < PostureBaseline.angledYaw {
            // Close to the camera, body pose often finds no body at all, while the outline shows both shoulders.
            f.shoulderSource = .outline
            let outline = VNGeneratePersonSegmentationRequest()
            outline.qualityLevel = .fast
            outline.outputPixelFormat = kCVPixelFormatType_OneComponent8
            try? handler.perform([body, outline])
            if let mask = outline.results?.first?.pixelBuffer {
                let s = PersonOutline(mask).shoulders(face: box)
                f.leftShoulder = s.left.map(at)
                f.rightShoulder = s.right.map(at)
            }
        } else {
            // From the side, body pose also places the shoulders front to back (for head forward).
            f.shoulderSource = .halfSizePose
            try? VNImageRequestHandler(ciImage: HalfPicture.canvas(CIImage(cvPixelBuffer: pixels)), orientation: .up, options: [.ciContext: context]).perform([body])
            place = HalfPicture.picture
        }

        // The body whose nose is closest to that face.
        func noseDistance(_ o: VNHumanBodyPoseObservation) -> Double {
            guard let n = try? o.recognizedPoint(.nose), n.confidence > 0 else { return .greatestFiniteMagnitude }
            let p = place(n.location)
            return hypot(p.x - box.midX, p.y - box.midY)
        }
        guard let pose = body.results?.min(by: { noseDistance($0) < noseDistance($1) }) else { return f }
        func point(_ joint: VNHumanBodyPoseObservation.JointName) -> P2? {
            guard let p = try? pose.recognizedPoint(joint), p.confidence >= 0.3 else { return nil }
            return at(place(p.location))
        }
        f.nose = point(.nose)
        f.leftEye = point(.leftEye)
        f.rightEye = point(.rightEye)
        f.leftEar = point(.leftEar)
        f.rightEar = point(.rightEar)
        if f.shoulderSource == .halfSizePose {
            f.leftShoulder = point(.leftShoulder)
            f.rightShoulder = point(.rightShoulder)
        }
        return f
    }

    private static let context = CIContext()
}

extension PersonOutline {
    init(_ mask: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        let width = CVPixelBufferGetWidth(mask), height = CVPixelBufferGetHeight(mask), stride = CVPixelBufferGetBytesPerRow(mask)
        let base = CVPixelBufferGetBaseAddress(mask)!.assumingMemoryBound(to: UInt8.self)
        var values = [UInt8](repeating: 0, count: width * height)
        for row in 0..<height {
            for column in 0..<width { values[row * width + column] = base[row * stride + column] }
        }
        self.init(width: width, height: height, values: values)
    }
}
