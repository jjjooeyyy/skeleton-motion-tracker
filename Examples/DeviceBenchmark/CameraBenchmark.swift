import AVFoundation
import SkeletonMotionTracker
import SwiftUI
import Vision

/// Captures timing and predicted display points. Camera buffers stay on the
/// capture queue and are released after pose estimation.
final class CameraBenchmark: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Result: Sendable {
        let points: [Sample]
        let candidateAnchors: [Sample]
        let tapAccepted: Bool?
        let capturedAt: Double?
        let deliveredAt: Double
    }

    enum Failure: LocalizedError {
        case permission, camera, setup
        var errorDescription: String? {
            switch self {
            case .permission: "Camera permission is required for the device benchmark."
            case .camera: "No front camera is available."
            case .setup: "The camera session could not start."
            }
        }
    }

    private let queue = DispatchQueue(label: "tracker.benchmark.camera", qos: .userInitiated)
    private let session = AVCaptureSession()
    private let request = VNDetectHumanBodyPoseRequest()
    private let region = Region(x: 0, y: 0, width: 1, height: 1)
    private let pushUpViews: Bool
    private var detectorName = "vision"
    private var rtm: RTMPoseDetector?
    private var tracker: SubjectTracker
    private var pendingTap: SubjectTap?
    private var analyzer: PoseQualityAnalyzer
    private var frames = 0
    private var dropped = 0
    private var selected = 0
    private var predicted = 0
    private var failed = 0
    private var detectionTimes = [Double]()
    private let onFrame: @MainActor @Sendable (Result) -> Void

    private static let joints: [(SkeletonMotionTracker.Joint, VNHumanBodyPoseObservation.JointName)] = [
        (.leftShoulder, .leftShoulder), (.leftElbow, .leftElbow), (.leftWrist, .leftWrist),
        (.leftHip, .leftHip), (.leftKnee, .leftKnee), (.leftAnkle, .leftAnkle),
        (.rightShoulder, .rightShoulder), (.rightElbow, .rightElbow), (.rightWrist, .rightWrist),
        (.rightHip, .rightHip), (.rightKnee, .rightKnee), (.rightAnkle, .rightAnkle)
    ]

    init(model: WristTCN?, exercise: PoseQualityAnalyzer.Exercise,
         onFrame: @escaping @MainActor @Sendable (Result) -> Void) {
        pushUpViews = exercise == .pushUp
        tracker = SubjectTracker(acquisitionExercise: exercise)
        analyzer = PoseQualityAnalyzer(tcn: model, exercise: exercise)
        self.onFrame = onFrame
    }

    func selectSubject(at point: CGPoint) {
        queue.async { self.pendingTap = SubjectTap(x: point.x, y: point.y) }
    }

    func measure(seconds: Double) async throws -> String {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw Failure.permission }
        let start = try await withCheckedThrowingContinuation { (result: CheckedContinuation<Double, Error>) in
            queue.async {
                do {
                    try self.start()
                    result.resume(returning: CACurrentMediaTime())
                } catch { result.resume(throwing: error) }
            }
        }
        try? await Task.sleep(for: .seconds(seconds))
        return await withCheckedContinuation { result in
            queue.async {
                let elapsed = CACurrentMediaTime() - start
                self.session.stopRunning()
                let fps = String(format: "%.2f", Double(self.frames) / elapsed)
                let times = self.detectionTimes.sorted()
                func percentile(_ q: Double) -> String {
                    guard !times.isEmpty else { return "n/a" }
                    return String(format: "%.2f", times[Int(Double(times.count - 1) * q)])
                }
                result.resume(returning: "camera_fps=\(fps) frames=\(self.frames) dropped=\(self.dropped) " +
                    "tracked=\(self.selected) model_frames=\(self.predicted) detector=\(self.detectorName) " +
                    "detector_errors=\(self.failed) detector_p50_ms=\(percentile(0.5)) detector_p95_ms=\(percentile(0.95))")
            }
        }
    }

    private func start() throws {
        if ProcessInfo.processInfo.arguments.contains("--rtmpose") {
            guard let url = Bundle.main.url(forResource: "RTMPoseX", withExtension: "mlmodelc") else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "RTMPoseX.mlmodelc"])
            }
            let people = Bundle.main.url(forResource: "People", withExtension: "mlmodelc")
            let consensus = ProcessInfo.processInfo.arguments.contains("--consensus")
            rtm = try RTMPoseDetector(compiledModel: url, personModelURL: people, consensus: consensus)
            detectorName = consensus ? "rtmpose-consensus" : (people == nil ? "rtmpose-vision" : "rtmpose-yolox")
        }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
            throw Failure.camera
        }
        let input = try AVCaptureDeviceInput(device: camera)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        session.sessionPreset = .hd1280x720
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            throw Failure.setup
        }
        session.addInput(input)
        session.addOutput(output)
        if let connection = output.connection(with: .video),
           connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        session.commitConfiguration()
        try camera.lockForConfiguration()
        if camera.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }) {
            camera.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
            camera.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
        }
        camera.unlockForConfiguration()
        session.startRunning()
        guard session.isRunning else { throw Failure.setup }
    }

    private func analyze(_ result: TrackingResult, buffer: CVPixelBuffer) -> PoseQuality {
        let format = CVPixelBufferGetPixelFormatType(buffer)
        guard format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
              format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else {
            return analyzer.update(result, interior: region)
        }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else {
            return analyzer.update(result, interior: region)
        }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let pixels = UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt8.self),
                                         count: stride * CVPixelBufferGetHeightOfPlane(buffer, 0))
        return analyzer.update(result, interior: region, luminance: pixels, bytesPerRow: stride)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let delivered = CACurrentMediaTime()
        let timestamp = sampleBuffer.presentationTimeStamp
        guard timestamp.seconds.isFinite, let buffer = sampleBuffer.imageBuffer else { return }
        let pts = session.synchronizationClock.map {
            CMSyncConvertTime(timestamp, from: $0, to: CMClockGetHostTimeClock()).seconds
        }
        let captured = pts.flatMap { $0.isFinite && delivered - $0 >= 0 && delivered - $0 <= 1 ? $0 : nil }
        frames += 1
        let detectorStart = CACurrentMediaTime()
        let detections: [Frame]
        do {
            if let rtm {
                detections = try rtm.detect(buffer, timestamp: timestamp.seconds)
            } else {
                try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([request])
                let primary = (request.results ?? []).map { observation in
                    let samples = Self.joints.compactMap { joint, vision -> (SkeletonMotionTracker.Joint, Sample)? in
                        guard let p = try? observation.recognizedPoint(vision), p.confidence > 0 else { return nil }
                        return (joint, Sample(x: p.location.x, y: 1 - p.location.y, confidence: p.confidence))
                    }
                    return Frame(width: Double(CVPixelBufferGetWidth(buffer)), height: Double(CVPixelBufferGetHeight(buffer)),
                                 timestamp: timestamp.seconds, samples: Dictionary(uniqueKeysWithValues: samples))
                }
                if pushUpViews {
                    detections = (try? PushUpDetection.redetect(primary, buffer: buffer, timestamp: timestamp.seconds)) ?? primary
                } else {
                    detections = primary
                }
            }
        } catch {
            failed += 1
            detections = []
        }
        detectionTimes.append(1000 * (CACurrentMediaTime() - detectorStart))
        let landmarks: [Landmark] = [.shoulder, .hip, .knee]
        let chosen = pendingTap?.update(&tracker, in: detections, requiring: landmarks,
                                        crop: region, interior: region, at: timestamp.seconds)
        let resolved = pendingTap?.finished == true
        if resolved { pendingTap = nil }
        let result = chosen ?? tracker.track(detections, requiring: landmarks,
                                             crop: region, interior: region, at: timestamp.seconds)
        if result.detectionIndex != nil { selected += 1 }
        let quality = analyze(result, buffer: buffer)
        if !quality.temporalPredictions.isEmpty { predicted += 1 }
        let points = quality.display.values.map { value in
            switch value {
            case .smoothed(let p): return p
            case .predicted(let x, let y, _): return Sample(x: x, y: y, confidence: 0.5)
            }
        }
        let anchors = detections.flatMap { $0.tapAnchors(in: region) }
        let frame = Result(points: points, candidateAnchors: anchors,
                           tapAccepted: resolved ? chosen != nil : nil, capturedAt: captured, deliveredAt: delivered)
        Task { @MainActor in onFrame(frame) }
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) { dropped += 1 }
}

@MainActor
final class BenchmarkSurface: UIView {
    private var frameResult: CameraBenchmark.Result?
    private var captureLatency: [Double] = []
    private var drawLatency: [Double] = []
    private var coalesced = 0
    var onTap: ((CGPoint) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        isAccessibilityElement = true
        accessibilityLabel = "Subject selection view"
        accessibilityHint = "Tap a gray torso marker to lock that person."
    }

    required init?(coder: NSCoder) { nil }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let location = gesture.location(in: self)
        onTap?(CGPoint(x: location.x / bounds.width, y: location.y / bounds.height))
    }

    func update(_ frame: CameraBenchmark.Result) {
        if frameResult != nil { coalesced += 1 }
        frameResult = frame
        setNeedsDisplay()
    }

    func reset() {
        frameResult = nil
        captureLatency.removeAll()
        drawLatency.removeAll()
        coalesced = 0
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let result = frameResult, let context = UIGraphicsGetCurrentContext() else { return }
        frameResult = nil
        context.setFillColor(UIColor.gray.cgColor)
        for p in result.candidateAnchors {
            context.fillEllipse(in: CGRect(x: bounds.width * p.x - 8, y: bounds.height * p.y - 8, width: 16, height: 16))
        }
        context.setFillColor(UIColor.green.cgColor)
        for p in result.points {
            context.fillEllipse(in: CGRect(x: bounds.width * p.x - 2, y: bounds.height * p.y - 2, width: 4, height: 4))
        }
        let now = CACurrentMediaTime()
        drawLatency.append(1_000 * (now - result.deliveredAt))
        if let captured = result.capturedAt { captureLatency.append(1_000 * (now - captured)) }
    }

    var metrics: String {
        func p95(_ values: [Double]) -> String {
            guard !values.isEmpty else { return "n/a" }
            return String(format: "%.2f", values.sorted()[Int(Double(values.count - 1) * 0.95)])
        }
        return "drawn=\(drawLatency.count) coalesced=\(coalesced) callback_to_draw_p95_ms=\(p95(drawLatency)) pts_to_draw_p95_ms=\(p95(captureLatency)) pts_samples=\(captureLatency.count)"
    }
}

struct BenchmarkSurfaceView: UIViewRepresentable {
    let surface: BenchmarkSurface
    func makeUIView(context: Context) -> BenchmarkSurface { surface }
    func updateUIView(_ uiView: BenchmarkSurface, context: Context) {}
}
