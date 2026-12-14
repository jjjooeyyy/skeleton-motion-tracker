import TrackerCore

public enum Joint: UInt32, CaseIterable, Sendable {
    case leftShoulder, leftElbow, leftWrist, leftHip, leftKnee, leftAnkle
    case rightShoulder, rightElbow, rightWrist, rightHip, rightKnee, rightAnkle
    case nose, neck, root, leftEye, rightEye, leftEar, rightEar
}

public enum Landmark: UInt32, Sendable {
    case shoulder, elbow, wrist, hip, knee, ankle
}

public struct Sample: Sendable {
    let raw: STSample
    public var x: Double { raw.x }
    public var y: Double { raw.y }
    public var confidence: Float { raw.confidence }

    public init(x: Double, y: Double, confidence: Float) {
        raw = STSample(x: x, y: y, confidence: confidence)
    }
}

public struct Frame: Sendable {
    public var width: Double { raw.width }
    public var height: Double { raw.height }
    public var timestamp: Double { raw.timestamp }

    public subscript(joint: Joint) -> Sample? {
        guard raw.present & (1 << joint.rawValue) != 0 else { return nil }
        var frame = raw
        let value = st_get_sample(&frame, joint.rawValue)
        return Sample(x: value.x, y: value.y, confidence: value.confidence)
    }

    fileprivate init(raw: STFrame) { self.raw = raw }

    let raw: STFrame

    public init(width: Double, height: Double, timestamp: Double, samples: [Joint: Sample]) {
        var frame = STFrame()
        frame.width = width
        frame.height = height
        frame.timestamp = timestamp
        for (joint, sample) in samples {
            st_set_sample(&frame, joint.rawValue, sample.raw)
        }
        raw = frame
    }
}

public struct Region {
    let raw: STRegion

    public init(x: Double, y: Double, width: Double, height: Double) {
        raw = STRegion(x: x, y: y, width: width, height: height)
    }

    public func contains(_ sample: Sample) -> Bool {
        st_sample_is_visible(sample.raw, raw)
    }
}

public enum TrackingReason: String, Sendable {
    case selected, invalidInput, noDetections, insufficientJoints, lowQuality, geometryRejected, ambiguous

    public init(_ code: STReason) {
        switch code {
        case ST_SELECTED: self = .selected
        case ST_NO_DETECTIONS: self = .noDetections
        case ST_INSUFFICIENT_JOINTS: self = .insufficientJoints
        case ST_LOW_QUALITY: self = .lowQuality
        case ST_GEOMETRY_REJECTED: self = .geometryRejected
        case ST_AMBIGUOUS: self = .ambiguous
        default: self = .invalidInput
        }
    }
}

public struct TrackingResult: Sendable {
    public enum State: Sendable { case searching, acquired, tracking, withheld, lost }
    public let state: State
    public let reason: TrackingReason
    public let lockID: UInt64?
    public let detectionIndex: Int?
    public let pose: Frame?
    public let usable: Bool
    public let complete: Bool
    public let swapped: Bool
    /// Suspect visible chains only. Missing joints must still be checked separately.
    public let suspectBends: Set<Joint>
}

public struct SubjectTracker: Sendable {
    public static var lossGrace: Double { st_loss_grace() }
    private var lock = STLock()
    private var generation: UInt64 = 0

    public init() {}

    public mutating func select(_ frames: [Frame], requiring landmarks: [Landmark],
                                crop: Region, interior: Region, at now: Double) -> Int? {
        track(frames, requiring: landmarks, crop: crop, interior: interior, at: now).detectionIndex
    }

    /// A lock may survive a miss. Only a current match has a pose.
    public mutating func track(_ frames: [Frame], requiring landmarks: [Landmark],
                               crop: Region, interior: Region, at now: Double) -> TrackingResult {
        let held = lock.matchedJoints != 0
        var decision = STDecision()
        let frames = frames.map(\.raw)
        let required = landmarks.map(\.rawValue)
        let index = st_select_detailed(&lock, frames, frames.count, required, required.count,
                                       crop.raw, interior.raw, now, &decision)
        let locked = lock.matchedJoints != 0
        if !held && locked { generation &+= 1 }
        let state: TrackingResult.State
        if index >= 0 { state = held ? .tracking : .acquired }
        else if locked { state = .withheld }
        else { state = held ? .lost : .searching }
        return TrackingResult(state: state, reason: TrackingReason(decision.reason),
                              lockID: locked ? generation : nil, detectionIndex: index >= 0 ? index : nil,
                              pose: index >= 0 ? Frame(raw: lock.previous) : nil,
                              usable: decision.usable, complete: decision.complete, swapped: decision.swapped,
                              suspectBends: decision.suspectBends == 0 ? [] : Set(Joint.allCases.filter {
                                  decision.suspectBends & (1 << $0.rawValue) != 0
                              }))
    }

    public mutating func reset() {
        st_reset(&lock)
    }
}
