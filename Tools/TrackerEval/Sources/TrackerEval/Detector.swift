import AVFoundation
import CoreVideo
import Foundation
import Vision
@_spi(Diagnostics) import SkeletonMotionTracker
import ImageIO

struct DetectionOptions {
    var traceDirectory: URL?
    var consensus = false
    var people: URL?
    var rtmpose: URL?
    var pushUpViews = false
    var viewport: (width: Double, height: Double)?
    var stride = 1
    var maxFrames: Int?
    var start: Double?
    var duration: Double?
}

struct DetectionResult {
    var consensus = false
    var usedYOLOX = false
    var usedRTMPose = false
    var pushUpViews = false
    var ticks: [FixtureTick]
    var videoWidth: Double
    var videoHeight: Double
    var nominalFrameRate: Double
    var framesRead: Int
    var detectionMs: [Double]
    var detectionCounts: [Int]
    var transformIsIdentity: Bool
    var warnings: [String]
}

struct DetectSidecar: Codable {
    var tool: String
    var video: String
    var videoWidth: Double
    var videoHeight: Double
    var nominalFrameRate: Double
    var framesRead: Int
    var processedFrames: Int
    var detector: String
    var groundTruth: String
    var viewportWidth: Double
    var viewportHeight: Double
    var mirror: Int
    var transformIsIdentity: Bool
    var perFrameDetectionMs: [Double]
    var perFrameDetectionCount: [Int]
    var warnings: [String]
}

struct DetectorError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

enum Detector {
    static let detectorName = "VNDetectHumanBodyPoseRequest"

    // Vision landmark names are side-relative like the tracker IDs.
    static let visionToTracker: [VNHumanBodyPoseObservation.JointName: Int] = [
        VNHumanBodyPoseObservation.JointName.leftShoulder: 0,
        VNHumanBodyPoseObservation.JointName.leftElbow: 1,
        VNHumanBodyPoseObservation.JointName.leftWrist: 2,
        VNHumanBodyPoseObservation.JointName.leftHip: 3,
        VNHumanBodyPoseObservation.JointName.leftKnee: 4,
        VNHumanBodyPoseObservation.JointName.leftAnkle: 5,
        VNHumanBodyPoseObservation.JointName.rightShoulder: 6,
        VNHumanBodyPoseObservation.JointName.rightElbow: 7,
        VNHumanBodyPoseObservation.JointName.rightWrist: 8,
        VNHumanBodyPoseObservation.JointName.rightHip: 9,
        VNHumanBodyPoseObservation.JointName.rightKnee: 10,
        VNHumanBodyPoseObservation.JointName.rightAnkle: 11,
        VNHumanBodyPoseObservation.JointName.nose: 12,
        VNHumanBodyPoseObservation.JointName.neck: 13,
        VNHumanBodyPoseObservation.JointName.root: 14,
        VNHumanBodyPoseObservation.JointName.leftEye: 15,
        VNHumanBodyPoseObservation.JointName.rightEye: 16,
        VNHumanBodyPoseObservation.JointName.leftEar: 17,
        VNHumanBodyPoseObservation.JointName.rightEar: 18
    ]

    private static func fixture(_ pose: Frame) -> FixtureFrame {
        FixtureFrame(width: pose.width, height: pose.height, timestamp: pose.timestamp,
                     joints: Joint.allCases.compactMap { j in
            pose[j].map { FixtureJoint(id: Int(j.rawValue), x: $0.x, y: $0.y, confidence: $0.confidence) }
        })
    }

    static func detect(video url: URL, options: DetectionOptions, shared: RTMPoseDetector? = nil) async throws -> DetectionResult {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw DetectorError("no video track in \(url.path)")
        }

        var warnings: [String] = []
        let transform = try await track.load(.preferredTransform)
        let nominalFrameRate = Double(try await track.load(.nominalFrameRate))
        let transformIsIdentity = transform == CGAffineTransform.identity
        // AVFoundation stores quarter turns as a display matrix. Translation
        // only repositions the rotated bounds and does not affect Vision.
        let orientation: CGImagePropertyOrientation
        let matrix = [transform.a, transform.b, transform.c, transform.d]
        let rounded = matrix.map { $0.rounded() }
        guard zip(matrix, rounded).allSatisfy({ abs($0 - $1) < 0.001 }) else {
            throw DetectorError("unsupported video transform; normalize the video first")
        }
        switch rounded {
        case [1, 0, 0, 1]: orientation = .up
        case [0, 1, -1, 0]: orientation = .right
        case [-1, 0, 0, -1]: orientation = .down
        case [0, -1, 1, 0]: orientation = .left
        default: throw DetectorError("unsupported video transform; normalize the video first")
        }
        let quarterTurn = orientation == .right || orientation == .left

        guard (!options.pushUpViews && options.rtmpose == nil) || orientation == .up else {
            throw DetectorError("normalize the video orientation before using additional detectors")
        }
        let rtm = try shared ?? options.rtmpose.map { try RTMPoseDetector(compiledModel: $0, personModelURL: options.people, consensus: options.consensus) }
        rtm?.reset()
        var traceFile: FileHandle?
        let run = options.traceDirectory.map { _ in UUID().uuidString }
        if let directory = options.traceDirectory, let run {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let traceURL = directory.appendingPathComponent(url.lastPathComponent + "." + run + ".pose.jsonl")
            try Data().write(to: traceURL, options: .withoutOverwriting)
            traceFile = try FileHandle(forWritingTo: traceURL)
        }
        defer { try? traceFile?.close() }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw DetectorError("cannot read \(url.path): "
                                + (reader.error?.localizedDescription ?? "unknown error"))
        }

        let request = VNDetectHumanBodyPoseRequest()
        let stride = max(1, options.stride)
        var ticks: [FixtureTick] = []
        var detectionMs: [Double] = []
        var detectionCounts: [Int] = []
        var decoded = 0
        var imageSize: (width: Double, height: Double)?

        while reader.status == .reading, let sample = output.copyNextSampleBuffer() {
            decoded += 1
            let seconds = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if let start = options.start, seconds < start { continue }
            if let start = options.start, let duration = options.duration,
               seconds > start + duration { break }
            if (decoded - 1) % stride != 0 { continue }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }

            let rawWidth = Double(CVPixelBufferGetWidth(pixelBuffer))
            let rawHeight = Double(CVPixelBufferGetHeight(pixelBuffer))
            let (width, height) = quarterTurn ? (rawHeight, rawWidth) : (rawWidth, rawHeight)
            if imageSize == nil { imageSize = (width, height) }
            let viewport = options.viewport ?? (width, height)

            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
            let started = DispatchTime.now()
            var observations: [VNHumanBodyPoseObservation] = []
            if rtm == nil {
                do {
                    try handler.perform([request])
                    observations = request.results ?? []
                } catch {
                    warnings.append("detection failed at \(seconds)s: \(error.localizedDescription)")
                }
            }

            var frames: [FixtureFrame] = []
            for observation in observations {
                var joints: [FixtureJoint] = []
                if let points = try? observation.recognizedPoints(.all) {
                    for (key, point) in points {
                        guard let id = visionToTracker[key], point.confidence > 0 else { continue }
                        // Vision reports normalized points with the origin at the bottom left.
                        joints.append(FixtureJoint(id: id,
                                                   x: Double(point.location.x),
                                                   y: 1 - Double(point.location.y),
                                                   confidence: point.confidence))
                    }
                }
                joints.sort { $0.id < $1.id }
                frames.append(FixtureFrame(width: width, height: height,
                                           timestamp: seconds, joints: joints))
            }

            if let rtm {
                let trace = run.map { PoseTrace(run: $0, clip: url.lastPathComponent,
                                                frame: decoded - 1, timestamp: seconds) }
                frames = try rtm.detect(pixelBuffer, timestamp: seconds, trace: trace).map(Self.fixture)
                if let trace, let traceFile {
                    var data = try JSONEncoder().encode(trace)
                    data.append(10)
                    try traceFile.write(contentsOf: data)
                }
            } else if options.pushUpViews {
                let primary = frames.map { f in
                    Frame(width: width, height: height, timestamp: seconds,
                          samples: Dictionary(uniqueKeysWithValues: f.joints.map {
                              (Joint(rawValue: UInt32($0.id))!, Sample(x: $0.x, y: $0.y, confidence: $0.confidence))
                          }))
                }
                let detections = try PushUpDetection.redetect(primary, buffer: pixelBuffer, timestamp: seconds)
                frames = detections.map(Self.fixture)
            }
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
            // No ground truth exists for a detected clip, so the expectation slot stays -1.
            ticks.append(FixtureTick(now: seconds, viewportWidth: viewport.width,
                                     viewportHeight: viewport.height, mirror: 0,
                                     expectedIndex: -1, frames: frames))
            detectionMs.append(elapsed)
            detectionCounts.append(frames.count)
            if let maxFrames = options.maxFrames, ticks.count >= maxFrames { break }
        }

        if reader.status == .failed {
            throw DetectorError("reading \(url.path) failed: "
                                + (reader.error?.localizedDescription ?? "unknown error"))
        }
        guard let size = imageSize, !ticks.isEmpty else {
            throw DetectorError("no video frames decoded from \(url.path)")
        }

        return DetectionResult(consensus: options.consensus, usedYOLOX: options.people != nil,
                               usedRTMPose: rtm != nil, pushUpViews: options.pushUpViews,
                               ticks: ticks, videoWidth: size.width, videoHeight: size.height,
                               nominalFrameRate: nominalFrameRate,
                               framesRead: decoded, detectionMs: detectionMs,
                               detectionCounts: detectionCounts,
                               transformIsIdentity: transformIsIdentity, warnings: warnings)
    }

    static func sidecar(for result: DetectionResult, video: URL) -> DetectSidecar {
        let viewport = result.ticks[0]
        let name: String
        if result.consensus { name = "Vision + YOLOX + RTMPose-X Core ML" }
        else if result.usedYOLOX { name = "YOLOX + RTMPose-X Core ML" }
        else if result.usedRTMPose { name = "Vision human rectangles + RTMPose-X Core ML" }
        else if result.pushUpViews { name = detectorName + " + push-up quarter turns" }
        else { name = detectorName }
        return DetectSidecar(
            tool: "tracker-eval detect",
            video: video.path,
            videoWidth: result.videoWidth,
            videoHeight: result.videoHeight,
            nominalFrameRate: result.nominalFrameRate,
            framesRead: result.framesRead,
            processedFrames: result.ticks.count,
            detector: name,
            groundTruth: "none",
            viewportWidth: viewport.viewportWidth,
            viewportHeight: viewport.viewportHeight,
            mirror: viewport.mirror,
            transformIsIdentity: result.transformIsIdentity,
            perFrameDetectionMs: result.detectionMs,
            perFrameDetectionCount: result.detectionCounts,
            warnings: result.warnings
        )
    }
}
