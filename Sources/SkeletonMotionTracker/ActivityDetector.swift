import Foundation
import TrackerCore

/// Exercise category inferred automatically from continuous 2D skeleton motion.
public enum ActivityKind: String, CaseIterable, Sendable {
    case unknown
    case squat
    case pushUp
    case bicepCurl
    case lunge
    case shoulderPress
    case jumpingJack

    init(_ code: STActivityKind) {
        switch code {
        case ST_ACTIVITY_SQUAT: self = .squat
        case ST_ACTIVITY_PUSH_UP: self = .pushUp
        case ST_ACTIVITY_BICEP_CURL: self = .bicepCurl
        case ST_ACTIVITY_LUNGE: self = .lunge
        case ST_ACTIVITY_SHOULDER_PRESS: self = .shoulderPress
        case ST_ACTIVITY_JUMPING_JACK: self = .jumpingJack
        default: self = .unknown
        }
    }
}

/// Body side contributing evidence to an activity classification.
public enum ActivitySide: String, Hashable, CaseIterable, Sendable {
    case left
    case right
}

/// Classification result for a batch clip or active sliding window.
public struct ActivityAssessment: Equatable, Sendable {
    public let kind: ActivityKind
    /// Primary angle landmark tracked for this activity, or nil when unknown.
    public let primaryLandmark: Landmark?
    /// Body sides that satisfied the activity rules.
    public let sides: Set<ActivitySide>
    /// Number of frames currently retained in the evaluated window or slice.
    public let windowFrames: Int

    public init(kind: ActivityKind, primaryLandmark: Landmark?, sides: Set<ActivitySide>, windowFrames: Int) {
        self.kind = kind
        self.primaryLandmark = primaryLandmark
        self.sides = sides
        self.windowFrames = windowFrames
    }

    init(_ raw: STActivityResult) {
        let resolvedKind = ActivityKind(raw.kind)
        self.kind = resolvedKind
        self.primaryLandmark = resolvedKind == .unknown ? nil : Landmark(rawValue: raw.primaryLandmark)
        var matched: Set<ActivitySide> = []
        if raw.sides & UInt32(ST_ACTIVITY_SIDE_LEFT) != 0 { matched.insert(.left) }
        if raw.sides & UInt32(ST_ACTIVITY_SIDE_RIGHT) != 0 { matched.insert(.right) }
        self.sides = matched
        self.windowFrames = Int(raw.windowFrames)
    }

    /// Concrete left/right joints corresponding to `primaryLandmark` and `sides`.
    public var activeJoints: Set<Joint> {
        guard let landmark = primaryLandmark else { return [] }
        var joints: Set<Joint> = []
        for side in sides {
            let offset: UInt32 = side == .left ? 0 : UInt32(ST_LANDMARK_COUNT)
            if let joint = Joint(rawValue: offset + landmark.rawValue) {
                joints.insert(joint)
            }
        }
        return joints
    }
}

/// Stateful sliding-window activity detector for one SubjectTracker stream.
/// Pass every TrackingResult, including misses. Resets on lock loss, new locks,
/// dimension changes, non-advancing timestamps or gaps exceeding `maxGap`.
public struct ActivityDetector: Sendable {
    private var stream = STActivityStream()

    public init(windowDuration: Double = 5.0,
                maxGap: Double = 0.15,
                maxFrames: Int = Int(ST_ACTIVITY_STREAM_CAPACITY)) {
        var config = STActivityStreamConfig(
            windowDuration: windowDuration,
            maxGap: maxGap,
            maxFrames: min(max(1, maxFrames), Int(ST_ACTIVITY_STREAM_CAPACITY))
        )
        st_activity_stream_init(&stream, &config)
    }

    public mutating func reset() {
        st_activity_stream_reset(&stream)
    }

    /// Feed one tracker result into the sliding window and return the current verdict.
    /// Passing `interior` excludes joints outside the visible region.
    public mutating func update(_ result: TrackingResult, interior: Region? = nil) -> ActivityAssessment {
        guard result.usable, let pose = result.pose, let lockID = result.lockID else {
            reset()
            return ActivityAssessment(kind: .unknown, primaryLandmark: nil, sides: [], windowFrames: 0)
        }
        return update(frame: pose, lockID: lockID, suspectBends: result.suspectBends,
                      acquired: result.state == .acquired, interior: interior)
    }

    /// Feed one frame directly into the sliding window (useful with custom detectors or replay streams).
    public mutating func update(frame: Frame, lockID: UInt64?,
                                suspectBends: Set<Joint> = [],
                                acquired: Bool = false,
                                interior: Region? = nil) -> ActivityAssessment {
        guard let lockID, lockID != 0 else {
            reset()
            return ActivityAssessment(kind: .unknown, primaryLandmark: nil, sides: [], windowFrames: 0)
        }
        var sample = Self.makeSample(pose: frame, lockID: lockID, suspectBends: suspectBends, interior: interior)
        let raw = st_activity_stream_update(&stream, &sample, acquired)
        return ActivityAssessment(raw)
    }

    /// Classify a complete recorded sequence of frames using the exact batch rules.
    public static func classify(_ samples: [(frame: Frame, lockID: UInt64?, suspectBends: Set<Joint>)],
                                interior: Region? = nil) -> ActivityAssessment {
        guard !samples.isEmpty else {
            return ActivityAssessment(kind: .unknown, primaryLandmark: nil, sides: [], windowFrames: 0)
        }
        let rawSamples = samples.map { entry in
            makeSample(pose: entry.frame, lockID: entry.lockID ?? 0,
                       suspectBends: entry.suspectBends, interior: interior)
        }
        let raw = rawSamples.withUnsafeBufferPointer { buffer in
            st_activity_classify(buffer.baseAddress, buffer.count)
        }
        return ActivityAssessment(raw)
    }

    /// Classify a recorded sequence of TrackingResult values using the exact batch rules.
    public static func classify(_ results: [TrackingResult], interior: Region? = nil) -> ActivityAssessment {
        guard !results.isEmpty else {
            return ActivityAssessment(kind: .unknown, primaryLandmark: nil, sides: [], windowFrames: 0)
        }
        let rawSamples = results.map { result -> STActivitySample in
            guard result.usable, let pose = result.pose, let lockID = result.lockID else {
                var empty = STActivitySample()
                empty.frame.timestamp = result.pose?.timestamp ?? .nan
                return empty
            }
            return makeSample(pose: pose, lockID: lockID, suspectBends: result.suspectBends, interior: interior)
        }
        let raw = rawSamples.withUnsafeBufferPointer { buffer in
            st_activity_classify(buffer.baseAddress, buffer.count)
        }
        return ActivityAssessment(raw)
    }

    private static func makeSample(pose: Frame, lockID: UInt64,
                                   suspectBends: Set<Joint>, interior: Region?) -> STActivitySample {
        var rawFrame = pose.raw
        if let interior {
            for rawIndex in UInt32(0)..<UInt32(2 * ST_LANDMARK_COUNT) {
                let bit = UInt32(1) << rawIndex
                guard rawFrame.present & bit != 0 else { continue }
                let sample = st_get_sample(&rawFrame, rawIndex)
                if !st_sample_is_visible(sample, interior.raw) {
                    rawFrame.present &= ~bit
                }
            }
        }
        var suspectMask: UInt32 = 0
        for joint in suspectBends where joint.rawValue < UInt32(2 * ST_LANDMARK_COUNT) {
            suspectMask |= UInt32(1) << joint.rawValue
        }
        return STActivitySample(frame: rawFrame, lockID: lockID, suspectBends: suspectMask)
    }
}
