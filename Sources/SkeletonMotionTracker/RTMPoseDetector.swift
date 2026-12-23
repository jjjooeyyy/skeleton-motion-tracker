#if canImport(CoreML) && canImport(CoreImage) && canImport(Vision)
import CoreML
import CoreImage
import Vision

/// One instance per serial capture queue. Input buffers must be upright.
@available(iOS 16, macOS 13, tvOS 16, *)
public final class RTMPoseDetector {
    public enum Failure: Error { case invalidModel, invalidOutput, allocation }
    private let consensus: Bool
    private let model: MLModel
    private let personModel: MLModel?
    private let personInput: CVPixelBuffer?
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let input: CVPixelBuffer
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let people = VNDetectHumanRectanglesRequest()

    /// Load a compiled RTMPose-X model off the capture thread.
    public init(compiledModel: URL, personModelURL: URL? = nil, consensus: Bool = false) throws {
        guard !consensus || personModelURL != nil else { throw Failure.invalidModel }
        self.consensus = consensus
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        model = try MLModel(contentsOf: compiledModel, configuration: configuration)
        guard let image = model.modelDescription.inputDescriptionsByName["image"]?.imageConstraint,
              image.pixelsWide == 288, image.pixelsHigh == 384 else { throw Failure.invalidModel }
        personModel = try personModelURL.map { try MLModel(contentsOf: $0, configuration: configuration) }
        personInput = personModel == nil ? nil : try Self.allocate(416, 416)
        input = try Self.allocate(288, 384)
        people.upperBodyOnly = false
    }

    private static func allocate(_ width: Int, _ height: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let options = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, options, &buffer) == kCVReturnSuccess,
              let buffer else { throw Failure.allocation }
        return buffer
    }

    // Pixel coordinates, top left origin. Allow padding outside the image.
    static func crop(_ box: CGRect) -> CGRect {
        let width = max(box.width, box.height * 0.75) * 1.25
        let height = width / 0.75
        return CGRect(x: box.midX - width / 2, y: box.midY - height / 2, width: width, height: height)
    }

    static func decode(x: MLMultiArray, y: MLMultiArray, crop: CGRect, size: CGSize,
                       timestamp: Double) throws -> Frame {
        guard x.shape == [1, 17, 576], y.shape == [1, 17, 768],
              x.dataType == .float32, y.dataType == .float32 else { throw Failure.invalidOutput }
        func peak(_ values: MLMultiArray, _ index: Int) throws -> (Double, Float) {
            let row = values.strides[1].intValue * index
            let step = values.strides[2].intValue
            let count = values.shape[2].intValue
            return try values.withUnsafeBytes { bytes in
                let data = bytes.bindMemory(to: Float.self)
                var best = -Float.infinity, location = 0
                for i in 0..<count {
                    let value = data[row + step * i]
                    guard value.isFinite else { throw Failure.invalidOutput }
                    if value > best { best = value; location = i }
                }
                return (Double(location) / Double(count), best)
            }
        }
        var samples = [Joint: Sample]()
        for (id, k) in [5,7,9,11,13,15,6,8,10,12,14,16].enumerated() {
            let (u, a) = try peak(x, k), (v, b) = try peak(y, k)
            let confidence = min(1, a * 0.5 + b * 0.5)
            guard confidence > 0, let joint = Joint(rawValue: UInt32(id)) else { continue }
            samples[joint] = Sample(x: (crop.minX + u * crop.width) / size.width,
                                    y: (crop.minY + v * crop.height) / size.height, confidence: confidence)
        }
        return Frame(width: size.width, height: size.height, timestamp: timestamp, samples: samples)
    }

    static func suppress(_ candidates: [(CGRect, Float)]) -> [CGRect] {
        var kept = [CGRect]()
        for (box, score) in candidates.sorted(by: { $0.1 > $1.1 }) {
            guard score > 0.3, score.isFinite, !box.isEmpty, !box.isInfinite else { continue }
            let overlaps = kept.contains { other in
                let intersection = box.intersection(other)
                guard !intersection.isNull else { return false }
                let shared = intersection.width * intersection.height
                return shared > 0.65 * (box.width * box.height + other.width * other.height - shared)
            }
            if !overlaps { kept.append(box) }
            if kept.count == 100 { break }
        }
        return kept
    }

    private func personBoxes(_ source: CIImage, model: MLModel, input: CVPixelBuffer) throws -> [CGRect] {
        let size = source.extent.size
        let ratio = 416 / max(size.width, size.height)
        let width = floor(size.width * ratio), height = floor(size.height * ratio)
        let transform = CGAffineTransform(a: width / size.width, b: 0, c: 0,
                                          d: height / size.height, tx: 0, ty: 416 - height)
        let gray = CGFloat(114) / 255
        let background = CIImage(color: CIColor(red: gray, green: gray, blue: gray))
        let padded = source.transformed(by: transform).composited(over: background)
        context.render(padded, to: input, bounds: CGRect(x: 0, y: 0, width: 416, height: 416),
                       colorSpace: colorSpace)
        let features = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: input)])
        let result = try model.prediction(from: features)
        guard let boxes = result.featureValue(for: "boxes")?.multiArrayValue,
              let scores = result.featureValue(for: "scores")?.multiArrayValue,
              boxes.shape == [1, 3549, 4], scores.shape == [1, 3549],
              scores.dataType == .float32 else { throw Failure.invalidOutput }
        let step = scores.strides[1].intValue
        var candidates = [(CGRect, Float)]()
        scores.withUnsafeBytes { bytes in
            let confidence = bytes.bindMemory(to: Float.self)
            for i in 0..<3549 where confidence[i * step] > 0.3 {
                func coordinate(_ j: Int) -> Double {
                    boxes[[0, NSNumber(value: i), NSNumber(value: j)]].doubleValue / ratio
                }
                let x = coordinate(0), y = coordinate(1)
                let box = CGRect(x: x, y: y, width: coordinate(2) - x, height: coordinate(3) - y)
                candidates.append((box, confidence[i * step]))
            }
        }
        return Self.suppress(candidates)
    }

    struct Body {
        let pose: Frame
        var traceID = -1
        let score: Float
        let torso: [CGPoint]
        let length: Double
        let sourceTime: Double

        init?(_ pose: Frame, sourceTime: Double) {
            let score = Joint.allCases.reduce(Float(0)) { $0 + (pose[$1]?.confidence ?? 0) } / 12
            guard score > 0.32, max(pose[.leftShoulder]?.confidence ?? 0,
                                  pose[.rightShoulder]?.confidence ?? 0) > 0.32 else { return nil }
            self.pose = pose
            self.score = score
            self.sourceTime = sourceTime
            let points = [Joint.leftShoulder, .leftHip, .rightShoulder, .rightHip].compactMap { key in
                pose[key].map { CGPoint(x: $0.x * pose.width, y: $0.y * pose.height) }
            }
            torso = points
            if points.count == 4 {
                let left = hypot(points[0].x - points[1].x, points[0].y - points[1].y)
                let right = hypot(points[2].x - points[3].x, points[2].y - points[3].y)
                length = max(12, (left + right) / 2)
            } else {
                length = 0
            }
        }

        func near(_ other: Body, _ tolerance: Double) -> Bool {
            guard length > 0, other.length > 0 else { return false }
            let sum = zip(torso, other.torso).reduce(0.0) { result, pair in
                result + hypot(pair.0.x - pair.1.x, pair.0.y - pair.1.y)
            }
            return sum < 4 * tolerance * max(length, other.length)
        }

        func supportedStep(_ other: Body) -> Bool {
            guard torso.count == 4, other.torso.count == 4 else { return false }
            let xs = torso.map(\.x), ys = torso.map(\.y)
            guard let minX = xs.min(), let maxX = xs.max(),
                  let minY = ys.min(), let maxY = ys.max() else { return false }
            let limit = 0.45 * hypot(maxX - minX, maxY - minY)
            return zip(torso, other.torso).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) <= limit }
        }

        func box(_ padding: Double) -> CGRect? {
            let points = Joint.allCases.compactMap { pose[$0] }.filter { $0.confidence >= 0.4 }
            guard points.count >= 5, length > 0 else { return nil }
            let bounds = points.reduce(CGRect.null) { rect, sample in
                rect.union(CGRect(x: sample.x * pose.width, y: sample.y * pose.height, width: 0, height: 0))
            }
            return bounds.insetBy(dx: -padding * length, dy: -padding * length)
        }
    }

    /// A second crop can refine a measured point. Never introduce a new
    /// joint, boost its confidence, or combine ambiguous body matches.
    static func consensusPose(_ pose: Frame, alternatives: [Frame],
                              audit: PoseTrace.Fusion? = nil) -> Frame {
        let anchors: [Joint] = [.leftShoulder, .leftHip, .rightShoulder, .rightHip]
        func distance(_ a: Sample, _ b: Sample) -> Double {
            hypot((a.x - b.x) * pose.width, (a.y - b.y) * pose.height)
        }
        guard let a = pose[.leftShoulder], let b = pose[.leftHip],
              let c = pose[.rightShoulder], let d = pose[.rightHip] else { audit?.reason = "missingAnchor"; return pose }
        let length = (distance(a, b) + distance(c, d)) / 2
        let matches = alternatives.indices.filter { index in
            let other = alternatives[index]
            return pose.width == other.width && pose.height == other.height && pose.timestamp == other.timestamp &&
            anchors.allSatisfy { joint in
                guard let x = pose[joint], let y = other[joint] else { return false }
                return distance(x, y) < 0.30 * length
            }
        }
        audit?.aligned = matches
        guard matches.count == 1, let index = matches.first else {
            audit?.reason = matches.isEmpty ? "noAlignedTorso" : "ambiguous"
            return pose
        }
        let other = alternatives[index]
        guard anchors.allSatisfy({ min(pose[$0]?.confidence ?? 0, other[$0]?.confidence ?? 0) >= 0.5 })
        else { audit?.reason = "weakAnchor"; return pose }
        audit?.reason = "aligned"
        var samples = [Joint: Sample]()
        for joint in Joint.allCases {
            guard let point = pose[joint] else { continue }
            samples[joint] = point
            if let next = other[joint] {
                guard next.confidence > max(0.55, point.confidence + 0.02) else {
                    audit?.joints[String(describing: joint)] = "confidence"
                    continue
                }
                guard distance(point, next) < 0.20 * length else {
                    audit?.joints[String(describing: joint)] = "distance"
                    continue
                }
                audit?.joints[String(describing: joint)] = "average"
                samples[joint] = Sample(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2,
                                        confidence: point.confidence)
            } else { audit?.joints[String(describing: joint)] = "missingAlternative" }
        }
        return Frame(width: pose.width, height: pose.height, timestamp: pose.timestamp, samples: samples)
    }

    private func visionBoxes(_ buffer: CVPixelBuffer, size: CGSize) throws -> [CGRect] {
        try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([people])
        return (people.results ?? []).map { observation in
            let box = observation.boundingBox
            return CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                          width: box.width * size.width, height: box.height * size.height)
        }
    }

    private var recent = [Body]()

    /// Clear crop history when switching camera or video.
    public func reset() { recent.removeAll() }

    // The serial caller waits before returning, including on inference failure.
    // Only the worker accesses the Vision request during a consensus frame.
    private final class RectangleJob: @unchecked Sendable {
        private let group = DispatchGroup()
        private var result: Result<[CGRect], Error>?

        init(_ work: @escaping () throws -> [CGRect]) {
            DispatchQueue.global(qos: .userInitiated).async(group: group) {
                self.result = Result { try work() }
            }
        }

        func wait() { group.wait() }
        func boxes() throws -> [CGRect] {
            wait()
            guard let result else { throw Failure.invalidOutput }
            return try result.get()
        }
    }

    static func clear(_ buffer: CVPixelBuffer) throws {
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw Failure.allocation }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw Failure.allocation }
        memset(base, 0, CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer))
    }

    static func render(_ source: CIImage, crop: CGRect, to buffer: CVPixelBuffer,
                       context: CIContext, colorSpace: CGColorSpace) throws {
        try clear(buffer)
        let size = source.extent.size
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let scale = Double(width) / crop.width
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                          tx: -crop.minX * scale, ty: (crop.maxY - size.height) * scale)
        context.render(source.transformed(by: transform), to: buffer,
                       bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       colorSpace: colorSpace)
    }

    static func shouldSkipHistory(_ prior: Body, matchedBy candidate: Body, at timestamp: Double) -> Bool {
        prior.near(candidate, 0.70) && candidate.score >= 0.52 &&
            candidate.length >= 0.70 * prior.length &&
            (prior.sourceTime == prior.pose.timestamp || timestamp - prior.pose.timestamp > 0.05 || prior.supportedStep(candidate))
    }

    static func canRefine(_ pose: Frame) -> Bool {
        [Joint.leftShoulder, .leftHip, .rightShoulder, .rightHip].allSatisfy {
            (pose[$0]?.confidence ?? 0) >= 0.5
        }
    }

    /// Supply top-left pixel boxes, or use the configured person detector.
    /// Explicit boxes disable crop history and automatic fallback.
    public func detect(_ buffer: CVPixelBuffer, timestamp: Double, boxes: [CGRect]? = nil) throws -> [Frame] {
        try detect(buffer, timestamp: timestamp, boxes: boxes, trace: nil)
    }

    @_spi(Diagnostics) public func detect(_ buffer: CVPixelBuffer, timestamp: Double,
                                         boxes: [CGRect]? = nil, trace: PoseTrace?) throws -> [Frame] {
        let source = CIImage(cvPixelBuffer: buffer)
        trace?.size = source.extent.size
        let size = source.extent.size
        let vision = consensus && boxes == nil ? RectangleJob {
            try self.visionBoxes(buffer, size: size)
        } : nil
        defer { vision?.wait() }
        var fullImage = false
        var candidates = boxes ?? []
        if boxes == nil {
            if let personModel, let personInput {
                candidates = try personBoxes(source, model: personModel, input: personInput)
            } else {
                candidates = try visionBoxes(buffer, size: size)
            }
            if candidates.isEmpty { fullImage = true; candidates = [source.extent] }
        }
        let origin = boxes != nil ? "explicit" : (personModel != nil ? "YOLOX" : "Vision")
        func measure(_ box: CGRect, since time: Double, sourceName: String, fallback: String) throws -> Body? {
            guard !box.isEmpty, !box.isInfinite, box.intersects(source.extent) else { return nil }
            let crop = Self.crop(box)
            try Self.render(source, crop: crop, to: input, context: context, colorSpace: colorSpace)
            let features = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: input)])
            let result = try model.prediction(from: features)
            guard let x = result.featureValue(for: "simcc_x")?.multiArrayValue,
                  let y = result.featureValue(for: "simcc_y")?.multiArrayValue else { throw Failure.invalidOutput }
            let frame = try Self.decode(x: x, y: y, crop: crop, size: size, timestamp: timestamp)
            var body = Body(frame, sourceTime: time)
            if let trace {
                let id = trace.record(frame, source: sourceName, box: box, crop: crop, time: time,
                                      score: body?.score, decision: fallback)
                body?.traceID = id
            }
            return body
        }
        func finish(_ bodies: [Body], alternatives: [Frame]? = nil) -> [Frame] {
            bodies.map { body in
                let audit = trace?.output(body.traceID)
                let result = alternatives.map { Self.consensusPose(body.pose, alternatives: $0, audit: audit) } ?? body.pose
                audit?.output = PoseTrace.points(result)
                return result
            }
        }
        var current = try candidates.compactMap {
            try measure($0, since: timestamp, sourceName: fullImage ? "fullImage" : origin, fallback: "duplicate")
        }
        guard boxes == nil, personModel != nil else {
            reset()
            return finish(current)
        }

        // The previous pose only defines the search area. Every returned
        // joint is measured again from the current image.
        let previous = recent.filter {
            let age = timestamp - $0.pose.timestamp
            return age > 0 && age <= 0.15 && timestamp - $0.sourceTime <= 1 &&
                $0.pose.width == size.width && $0.pose.height == size.height
        }
        for prior in previous {
            if current.contains(where: { Self.shouldSkipHistory(prior, matchedBy: $0, at: timestamp) }) { continue }
            if let box = prior.box(0.45), let fresh = try measure(box, since: prior.sourceTime, sourceName: "history", fallback: "priorDistance"),
               prior.near(fresh, 0.65) {
                trace?.measurements[fresh.traceID].decision = "duplicate"
                current.append(fresh)
            }
        }
        if !current.contains(where: { $0.score > 0.50 }) {
            let lower = CGRect(x: 0.23 * size.width, y: 0.42 * size.height,
                               width: 0.54 * size.width, height: 0.51 * size.height)
            if let fresh = try measure(lower, since: timestamp, sourceName: "lower", fallback: "weakLower"),
               fresh.score > 0.50 {
                trace?.measurements[fresh.traceID].decision = "duplicate"
                current.append(fresh)
            }
        }
        var kept = [Body]()
        for body in current.sorted(by: { $0.score > $1.score }) {
            if !kept.contains(where: { body.near($0, body.score < 0.50 ? 0.42 : 0.32) }) {
                kept.append(body)
            }
        }
        if kept.count == 1, previous.count == 1, let prior = previous.first, let body = kept.first,
           body.score < 0.70 || [Joint.leftHip, .rightHip, .leftKnee, .rightKnee].contains(where: {
               (body.pose[$0]?.confidence ?? 0) <= 0.5
           }), prior.near(body, 0.55), let box = prior.box(0.35),
           let fresh = try measure(box, since: body.sourceTime, sourceName: "refit", fallback: "distanceOrScore"),
           prior.near(fresh, 0.48), fresh.score > body.score + 0.025 {
            trace?.measurements[body.traceID].decision = "replacedByRefit"
            kept = [fresh]
        }
        recent = kept
        guard let vision, kept.contains(where: { Self.canRefine($0.pose) }) else { return finish(kept) }
        let rectangles = try vision.boxes()
        let alternatives = try (rectangles.isEmpty ? [source.extent] : rectangles).compactMap {
            box -> Frame? in
            guard let body = try measure(box, since: timestamp, sourceName: rectangles.isEmpty ? "fullImage" : "Vision",
                                         fallback: "alternative") else { return nil }
            trace?.alternatives.append(body.traceID)
            return body.pose
        }
        return finish(kept, alternatives: alternatives)
    }
}
#endif
