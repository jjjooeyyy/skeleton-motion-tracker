import Foundation
import TrackerCore

/// Repetition phase reported by an occlusion-aware RepCounter.
public enum RepPhase: String, CaseIterable, Equatable, Sendable {
    case unknown
    case ready
    case approaching
    case peak
    case returning

    init(_ code: STRepPhase) {
        switch code {
        case ST_REP_PHASE_READY: self = .ready
        case ST_REP_PHASE_APPROACHING: self = .approaching
        case ST_REP_PHASE_PEAK: self = .peak
        case ST_REP_PHASE_RETURNING: self = .returning
        default: self = .unknown
        }
    }
}

/// Per-frame output from RepCounter.
public struct RepUpdate: Equatable, Sendable {
    public let activity: ActivityKind
    public let phase: RepPhase
    public let reps: Int
    public let justCompletedRep: Bool
    /// True when no allowed side had a valid, non-suspect angle on this tick.
    public let isOccluded: Bool
    /// Measured angle in degrees for the active side(s), or nil when unknown/occluded.
    public let activeAngleDeg: Double?
    /// Body side(s) contributing to `activeAngleDeg` on this tick.
    public let activeSides: Set<ActivitySide>
    /// Allowed body side(s) withheld on this tick due to missing landmarks or `suspectBends`.
    public let occludedSides: Set<ActivitySide>
    public let lastRepDurationSec: Double?
    public let lastRepMinAngleDeg: Double?
    public let lastRepMaxAngleDeg: Double?

    public init(activity: ActivityKind,
                phase: RepPhase,
                reps: Int,
                justCompletedRep: Bool,
                isOccluded: Bool,
                activeAngleDeg: Double?,
                activeSides: Set<ActivitySide>,
                occludedSides: Set<ActivitySide>,
                lastRepDurationSec: Double?,
                lastRepMinAngleDeg: Double?,
                lastRepMaxAngleDeg: Double?) {
        self.activity = activity
        self.phase = phase
        self.reps = reps
        self.justCompletedRep = justCompletedRep
        self.isOccluded = isOccluded
        self.activeAngleDeg = activeAngleDeg
        self.activeSides = activeSides
        self.occludedSides = occludedSides
        self.lastRepDurationSec = lastRepDurationSec
        self.lastRepMinAngleDeg = lastRepMinAngleDeg
        self.lastRepMaxAngleDeg = lastRepMaxAngleDeg
    }

    init(_ raw: STRepState) {
        self.activity = ActivityKind(raw.activity)
        self.phase = RepPhase(raw.phase)
        self.reps = Int(raw.reps)
        self.justCompletedRep = raw.justCompletedRep
        self.isOccluded = raw.isOccluded
        self.activeAngleDeg = raw.activeAngleDeg.isFinite ? raw.activeAngleDeg : nil
        self.activeSides = Self.decodeSides(raw.activeSide)
        self.occludedSides = Self.decodeSides(raw.occludedSides)
        self.lastRepDurationSec = raw.lastRepDurationSec.isFinite ? raw.lastRepDurationSec : nil
        self.lastRepMinAngleDeg = raw.lastRepMinAngleDeg.isFinite ? raw.lastRepMinAngleDeg : nil
        self.lastRepMaxAngleDeg = raw.lastRepMaxAngleDeg.isFinite ? raw.lastRepMaxAngleDeg : nil
    }

    private static func decodeSides(_ mask: UInt32) -> Set<ActivitySide> {
        var sides: Set<ActivitySide> = []
        if mask & UInt32(ST_ACTIVITY_SIDE_LEFT) != 0 { sides.insert(.left) }
        if mask & UInt32(ST_ACTIVITY_SIDE_RIGHT) != 0 { sides.insert(.right) }
        return sides
    }
}

/// Stateful, occlusion-aware repetition counter for one SubjectTracker stream.
/// Refuses joint angles flagged in `suspectBends` or missing landmarks, prefers the clean visible side
/// during single-side occlusion, holds state briefly during full occlusion, and aborts unfinished
/// partial reps on prolonged occlusion, lock loss, lock changes, dimension changes, or time gaps.
public struct RepCounter: Sendable {
    private var raw = STRepCounter()

    public init(activity: ActivityKind = .unknown,
                maxGap: Double = 0.15,
                maxOcclusionDuration: Double = 0.50,
                minRepDuration: Double = 0.35,
                minDwellFrames: Int = 3,
                allowedSides: Set<ActivitySide> = []) {
        var config = STRepConfig(
            maxGap: maxGap,
            maxOcclusionDuration: maxOcclusionDuration,
            minRepDuration: minRepDuration,
            minDwellFrames: UInt32(max(1, minDwellFrames)),
            allowedSides: Self.encodeSides(allowedSides)
        )
        st_rep_init(&raw, activity.rawCoreKind, &config)
    }

    public var activity: ActivityKind {
        ActivityKind(raw.activity)
    }

    public var reps: Int {
        Int(raw.reps)
    }

    public mutating func setActivity(_ activity: ActivityKind) {
        st_rep_set_activity(&raw, activity.rawCoreKind)
    }

    public mutating func reset() {
        st_rep_reset(&raw)
    }

    /// Feed one tracker result into the rep counter.
    /// Optionally pass `activity` (for example from `ActivityDetector.update`) to latch onto or switch
    /// exercises dynamically; passing `.unknown` keeps the current concrete exercise active until a
    /// different concrete exercise is detected or `setActivity(.unknown)` / `reset()` is called.
    public mutating func update(_ result: TrackingResult,
                                interior: Region? = nil,
                                activity: ActivityKind? = nil) -> RepUpdate {
        if let activity, activity != .unknown {
            st_rep_set_activity(&raw, activity.rawCoreKind)
        }
        guard result.usable, let pose = result.pose, let lockID = result.lockID else {
            let state = st_rep_update(&raw, nil, false)
            return RepUpdate(state)
        }
        return update(frame: pose, lockID: lockID, suspectBends: result.suspectBends,
                      acquired: result.state == .acquired, interior: interior, activity: nil)
    }

    /// Feed one frame directly into the rep counter (useful with custom detectors or replay streams).
    public mutating func update(frame: Frame,
                                lockID: UInt64?,
                                suspectBends: Set<Joint> = [],
                                acquired: Bool = false,
                                interior: Region? = nil,
                                activity: ActivityKind? = nil) -> RepUpdate {
        if let activity, activity != .unknown {
            st_rep_set_activity(&raw, activity.rawCoreKind)
        }
        guard let lockID, lockID != 0 else {
            let state = st_rep_update(&raw, nil, false)
            return RepUpdate(state)
        }
        var sample = Self.makeSample(pose: frame, lockID: lockID,
                                     suspectBends: suspectBends, interior: interior)
        let state = st_rep_update(&raw, &sample, acquired)
        return RepUpdate(state)
    }

    private static func encodeSides(_ sides: Set<ActivitySide>) -> UInt32 {
        var mask: UInt32 = 0
        if sides.contains(.left) { mask |= UInt32(ST_ACTIVITY_SIDE_LEFT) }
        if sides.contains(.right) { mask |= UInt32(ST_ACTIVITY_SIDE_RIGHT) }
        return mask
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

private extension ActivityKind {
    var rawCoreKind: STActivityKind {
        switch self {
        case .squat: return ST_ACTIVITY_SQUAT
        case .pushUp: return ST_ACTIVITY_PUSH_UP
        case .bicepCurl: return ST_ACTIVITY_BICEP_CURL
        case .lunge: return ST_ACTIVITY_LUNGE
        case .shoulderPress: return ST_ACTIVITY_SHOULDER_PRESS
        case .jumpingJack: return ST_ACTIVITY_JUMPING_JACK
        case .unknown: return ST_ACTIVITY_UNKNOWN
        }
    }
}
