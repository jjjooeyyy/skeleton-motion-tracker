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

/// How to combine left and right angles when both sides are cleanly visible.
public enum RepCombineMode: String, CaseIterable, Equatable, Sendable, Codable {
    case min
    case mean
    case max

    var rawCoreMode: Int32 {
        switch self {
        case .min: return Int32(ST_REP_COMBINE_MIN.rawValue)
        case .mean: return Int32(ST_REP_COMBINE_MEAN.rawValue)
        case .max: return Int32(ST_REP_COMBINE_MAX.rawValue)
        }
    }

    init(_ raw: Int32) {
        switch raw {
        case Int32(ST_REP_COMBINE_MEAN.rawValue): self = .mean
        case Int32(ST_REP_COMBINE_MAX.rawValue): self = .max
        default: self = .min
        }
    }
}

/// Three distinct joints forming angle A-B-C with vertex at `vertex`.
/// Encodes and decodes as a 3-element JSON array of joint names (e.g. `["leftShoulder", "leftElbow", "leftWrist"]`)
/// or numeric `Joint` raw values.
public struct JointTriplet: Equatable, Sendable, Codable {
    public let a: Joint
    public let vertex: Joint
    public let c: Joint

    public init(_ a: Joint, _ vertex: Joint, _ c: Joint) {
        self.a = a
        self.vertex = vertex
        self.c = c
    }

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        self.a = try Self.decodeJoint(from: &container)
        self.vertex = try Self.decodeJoint(from: &container)
        self.c = try Self.decodeJoint(from: &container)
        if !container.isAtEnd {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "JointTriplet must contain exactly 3 joints"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(a.ruleJSONName)
        try container.encode(vertex.ruleJSONName)
        try container.encode(c.ruleJSONName)
    }

    private static func decodeJoint(from container: inout UnkeyedDecodingContainer) throws -> Joint {
        if let name = try? container.decode(String.self) {
            guard let joint = Joint.fromRuleJSONName(name) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Unknown joint name: \(name)"
                )
            }
            return joint
        }
        let raw = try container.decode(UInt32.self)
        guard let joint = Joint(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown joint index: \(raw)"
            )
        }
        return joint
    }
}

public enum CustomRepRuleError: Error, Equatable, Sendable {
    case invalidRule
}

/// Declarative motion rule driving `RepCounter` for arbitrary exercises without changing C++ core code.
/// Supports direct Swift construction as well as JSON encoding/decoding via `Codable`.
public struct CustomRepRule: Equatable, Sendable, Codable {
    public let name: String?
    public let description: String?
    public let leftTriplet: JointTriplet?
    public let rightTriplet: JointTriplet?
    public let leftSuspectJoints: Set<Joint>
    public let rightSuspectJoints: Set<Joint>
    /// `false`: bending/decreasing angle reaches peak (`readyAngleDeg > peakAngleDeg`).
    /// `true`: extending/increasing angle reaches peak (`readyAngleDeg < peakAngleDeg`).
    public let inverted: Bool
    public let readyAngleDeg: Double
    /// Optional hysteresis threshold when leaving ready toward peak (defaults to midpoint).
    public let enterApproachDeg: Double?
    public let peakAngleDeg: Double
    /// Optional hysteresis threshold when leaving peak toward ready (defaults to midpoint).
    public let exitPeakDeg: Double?
    /// Minimum range of motion (`repMaxAngle - repMinAngle`) required to count a rep.
    public let minRomDeg: Double
    public let combineMode: RepCombineMode
    /// Empty means inherit `RepCounter`'s `allowedSides` (both enabled sides by default).
    public let allowedSides: Set<ActivitySide>

    public init(name: String? = nil,
                description: String? = nil,
                leftTriplet: JointTriplet? = nil,
                rightTriplet: JointTriplet? = nil,
                leftSuspectJoints: Set<Joint> = [],
                rightSuspectJoints: Set<Joint> = [],
                inverted: Bool = false,
                readyAngleDeg: Double,
                enterApproachDeg: Double? = nil,
                peakAngleDeg: Double,
                exitPeakDeg: Double? = nil,
                minRomDeg: Double = 0.0,
                combineMode: RepCombineMode = .min,
                allowedSides: Set<ActivitySide> = []) {
        self.name = name
        self.description = description
        self.leftTriplet = leftTriplet
        self.rightTriplet = rightTriplet
        self.leftSuspectJoints = leftSuspectJoints
        self.rightSuspectJoints = rightSuspectJoints
        self.inverted = inverted
        self.readyAngleDeg = readyAngleDeg
        self.enterApproachDeg = enterApproachDeg
        self.peakAngleDeg = peakAngleDeg
        self.exitPeakDeg = exitPeakDeg
        self.minRomDeg = minRomDeg
        self.combineMode = combineMode
        self.allowedSides = allowedSides
    }

    enum CodingKeys: String, CodingKey {
        case name, description
        case leftTriplet, rightTriplet
        case leftSuspectJoints, rightSuspectJoints
        case inverted
        case readyAngleDeg, enterApproachDeg, peakAngleDeg, exitPeakDeg, minRomDeg
        case combineMode, allowedSides
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try c.decodeIfPresent(String.self, forKey: .name)
        self.description = try c.decodeIfPresent(String.self, forKey: .description)
        self.leftTriplet = try c.decodeIfPresent(JointTriplet.self, forKey: .leftTriplet)
        self.rightTriplet = try c.decodeIfPresent(JointTriplet.self, forKey: .rightTriplet)
        self.leftSuspectJoints = try Self.decodeJointSet(from: c, forKey: .leftSuspectJoints)
        self.rightSuspectJoints = try Self.decodeJointSet(from: c, forKey: .rightSuspectJoints)
        self.inverted = try c.decodeIfPresent(Bool.self, forKey: .inverted) ?? false
        self.readyAngleDeg = try c.decode(Double.self, forKey: .readyAngleDeg)
        self.enterApproachDeg = try c.decodeIfPresent(Double.self, forKey: .enterApproachDeg)
        self.peakAngleDeg = try c.decode(Double.self, forKey: .peakAngleDeg)
        self.exitPeakDeg = try c.decodeIfPresent(Double.self, forKey: .exitPeakDeg)
        self.minRomDeg = try c.decodeIfPresent(Double.self, forKey: .minRomDeg) ?? 0.0
        self.combineMode = try c.decodeIfPresent(RepCombineMode.self, forKey: .combineMode) ?? .min
        self.allowedSides = try Self.decodeSideSet(from: c, forKey: .allowedSides)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(leftTriplet, forKey: .leftTriplet)
        try c.encodeIfPresent(rightTriplet, forKey: .rightTriplet)
        try c.encode(leftSuspectJoints.sorted { $0.rawValue < $1.rawValue }.map(\.ruleJSONName),
                     forKey: .leftSuspectJoints)
        try c.encode(rightSuspectJoints.sorted { $0.rawValue < $1.rawValue }.map(\.ruleJSONName),
                     forKey: .rightSuspectJoints)
        try c.encode(inverted, forKey: .inverted)
        try c.encode(readyAngleDeg, forKey: .readyAngleDeg)
        try c.encodeIfPresent(enterApproachDeg, forKey: .enterApproachDeg)
        try c.encode(peakAngleDeg, forKey: .peakAngleDeg)
        try c.encodeIfPresent(exitPeakDeg, forKey: .exitPeakDeg)
        try c.encode(minRomDeg, forKey: .minRomDeg)
        try c.encode(combineMode, forKey: .combineMode)
        if !allowedSides.isEmpty {
            let names = ActivitySide.allCases.filter { allowedSides.contains($0) }.map(\.rawValue)
            try c.encode(names, forKey: .allowedSides)
        }
    }

    public static func fromJSON(_ data: Data) throws -> CustomRepRule {
        let rule = try JSONDecoder().decode(CustomRepRule.self, from: data)
        guard rule.validate() else { throw CustomRepRuleError.invalidRule }
        return rule
    }

    public func validate() -> Bool {
        var raw = rawCoreRule
        return st_rep_validate_rule(&raw)
    }

    /// Returns the built-in declarative rule for any of the 6 core exercises.
    public static func preset(for activity: ActivityKind) -> CustomRepRule? {
        var raw = STRepRuleSpec()
        guard st_rep_rule_for_activity(activity.rawCoreKind, &raw) else { return nil }
        return CustomRepRule(raw: raw, name: activity.rawValue)
    }

    /// Example preset: Pull-up / chin-up (bilateral elbow flexion with elbow occlusion guard).
    public static let pullUp = CustomRepRule(
        name: "pull_up",
        description: "Pull-up / chin-up tracked via bilateral elbow flexion with occlusion protection.",
        leftTriplet: JointTriplet(.leftShoulder, .leftElbow, .leftWrist),
        rightTriplet: JointTriplet(.rightShoulder, .rightElbow, .rightWrist),
        leftSuspectJoints: [.leftElbow],
        rightSuspectJoints: [.rightElbow],
        inverted: false,
        readyAngleDeg: 145.0,
        enterApproachDeg: 120.0,
        peakAngleDeg: 75.0,
        exitPeakDeg: 100.0,
        minRomDeg: 45.0,
        combineMode: .min,
        allowedSides: [.left, .right]
    )

    /// Example preset: Deadlift (hip-hinge extension from setup bend to standing lockout).
    public static let deadlift = CustomRepRule(
        name: "deadlift",
        description: "Deadlift tracked via bilateral hip extension from hinged setup to standing lockout.",
        leftTriplet: JointTriplet(.leftShoulder, .leftHip, .leftKnee),
        rightTriplet: JointTriplet(.rightShoulder, .rightHip, .rightKnee),
        leftSuspectJoints: [.leftKnee],
        rightSuspectJoints: [.rightKnee],
        inverted: true,
        readyAngleDeg: 110.0,
        enterApproachDeg: 130.0,
        peakAngleDeg: 160.0,
        exitPeakDeg: 140.0,
        minRomDeg: 40.0,
        combineMode: .mean,
        allowedSides: [.left, .right]
    )

    /// Example preset: Lateral raise (shoulder abduction from arms at sides to T-shape).
    public static let lateralRaise = CustomRepRule(
        name: "lateral_raise",
        description: "Dumbbell lateral raise tracked via bilateral shoulder abduction.",
        leftTriplet: JointTriplet(.leftHip, .leftShoulder, .leftElbow),
        rightTriplet: JointTriplet(.rightHip, .rightShoulder, .rightElbow),
        leftSuspectJoints: [.leftElbow],
        rightSuspectJoints: [.rightElbow],
        inverted: true,
        readyAngleDeg: 30.0,
        enterApproachDeg: 50.0,
        peakAngleDeg: 75.0,
        exitPeakDeg: 55.0,
        minRomDeg: 35.0,
        combineMode: .mean,
        allowedSides: [.left, .right]
    )

    /// Example preset: Sit-up / crunch (hip flexion from supine to upright torso).
    public static let sitUp = CustomRepRule(
        name: "sit_up",
        description: "Sit-up / crunch tracked via hip flexion from supine start to seated peak.",
        leftTriplet: JointTriplet(.leftShoulder, .leftHip, .leftKnee),
        rightTriplet: JointTriplet(.rightShoulder, .rightHip, .rightKnee),
        leftSuspectJoints: [.leftKnee],
        rightSuspectJoints: [.rightKnee],
        inverted: false,
        readyAngleDeg: 130.0,
        enterApproachDeg: 110.0,
        peakAngleDeg: 80.0,
        exitPeakDeg: 100.0,
        minRomDeg: 35.0,
        combineMode: .min,
        allowedSides: [.left, .right]
    )

    var rawCoreRule: STRepRuleSpec {
        let disabled = UInt32(ST_JOINT_COUNT)
        return STRepRuleSpec(
            leftA: leftTriplet?.a.rawValue ?? disabled,
            leftB: leftTriplet?.vertex.rawValue ?? disabled,
            leftC: leftTriplet?.c.rawValue ?? disabled,
            rightA: rightTriplet?.a.rawValue ?? disabled,
            rightB: rightTriplet?.vertex.rawValue ?? disabled,
            rightC: rightTriplet?.c.rawValue ?? disabled,
            leftSuspectMask: Self.encodeJointMask(leftSuspectJoints),
            rightSuspectMask: Self.encodeJointMask(rightSuspectJoints),
            inverted: inverted ? 1 : 0,
            readyAngleDeg: readyAngleDeg,
            enterApproachDeg: enterApproachDeg ?? .nan,
            peakAngleDeg: peakAngleDeg,
            exitPeakDeg: exitPeakDeg ?? .nan,
            minRomDeg: minRomDeg,
            combineMode: combineMode.rawCoreMode,
            allowedSides: Self.encodeSides(allowedSides)
        )
    }

    init(raw: STRepRuleSpec, name: String? = nil, description: String? = nil) {
        self.name = name
        self.description = description
        if let a = Joint(rawValue: raw.leftA), let b = Joint(rawValue: raw.leftB), let c = Joint(rawValue: raw.leftC) {
            self.leftTriplet = JointTriplet(a, b, c)
        } else {
            self.leftTriplet = nil
        }
        if let a = Joint(rawValue: raw.rightA), let b = Joint(rawValue: raw.rightB), let c = Joint(rawValue: raw.rightC) {
            self.rightTriplet = JointTriplet(a, b, c)
        } else {
            self.rightTriplet = nil
        }
        self.leftSuspectJoints = Self.decodeJointMask(raw.leftSuspectMask)
        self.rightSuspectJoints = Self.decodeJointMask(raw.rightSuspectMask)
        self.inverted = raw.inverted != 0
        self.readyAngleDeg = raw.readyAngleDeg
        self.enterApproachDeg = raw.enterApproachDeg.isFinite ? raw.enterApproachDeg : nil
        self.peakAngleDeg = raw.peakAngleDeg
        self.exitPeakDeg = raw.exitPeakDeg.isFinite ? raw.exitPeakDeg : nil
        self.minRomDeg = raw.minRomDeg
        self.combineMode = RepCombineMode(raw.combineMode)
        var sides: Set<ActivitySide> = []
        if raw.allowedSides & UInt32(ST_ACTIVITY_SIDE_LEFT) != 0 { sides.insert(.left) }
        if raw.allowedSides & UInt32(ST_ACTIVITY_SIDE_RIGHT) != 0 { sides.insert(.right) }
        self.allowedSides = sides
    }

    private static func encodeJointMask(_ joints: Set<Joint>) -> UInt32 {
        var mask: UInt32 = 0
        for joint in joints where joint.rawValue < UInt32(2 * ST_LANDMARK_COUNT) {
            mask |= UInt32(1) << joint.rawValue
        }
        return mask
    }

    private static func decodeJointMask(_ mask: UInt32) -> Set<Joint> {
        var out: Set<Joint> = []
        for idx in UInt32(0)..<UInt32(2 * ST_LANDMARK_COUNT) {
            if mask & (UInt32(1) << idx) != 0, let j = Joint(rawValue: idx) {
                out.insert(j)
            }
        }
        return out
    }

    private static func encodeSides(_ sides: Set<ActivitySide>) -> UInt32 {
        var mask: UInt32 = 0
        if sides.contains(.left) { mask |= UInt32(ST_ACTIVITY_SIDE_LEFT) }
        if sides.contains(.right) { mask |= UInt32(ST_ACTIVITY_SIDE_RIGHT) }
        return mask
    }

    private static func decodeJointSet(
        from container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws -> Set<Joint> {
        guard container.contains(key) else { return [] }
        if (try? container.decodeNil(forKey: key)) == true { return [] }
        var array = try container.nestedUnkeyedContainer(forKey: key)
        var out: Set<Joint> = []
        while !array.isAtEnd {
            if let name = try? array.decode(String.self) {
                guard let joint = Joint.fromRuleJSONName(name) else {
                    throw DecodingError.dataCorruptedError(
                        in: array,
                        debugDescription: "Unknown suspect joint name: \(name)"
                    )
                }
                out.insert(joint)
            } else {
                let raw = try array.decode(UInt32.self)
                guard let joint = Joint(rawValue: raw) else {
                    throw DecodingError.dataCorruptedError(
                        in: array,
                        debugDescription: "Unknown suspect joint index: \(raw)"
                    )
                }
                out.insert(joint)
            }
        }
        return out
    }

    private static func decodeSideSet(
        from container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws -> Set<ActivitySide> {
        guard container.contains(key) else { return [] }
        if (try? container.decodeNil(forKey: key)) == true { return [] }
        let names = try container.decode([String].self, forKey: key)
        var out: Set<ActivitySide> = []
        for rawName in names {
            switch rawName.lowercased() {
            case "left": out.insert(.left)
            case "right": out.insert(.right)
            default:
                throw DecodingError.dataCorruptedError(
                    forKey: key,
                    in: container,
                    debugDescription: "Unknown side name: \(rawName)"
                )
            }
        }
        return out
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

    /// Initialize with a validated declarative custom motion rule.
    public init(customRule: CustomRepRule,
                maxGap: Double = 0.15,
                maxOcclusionDuration: Double = 0.50,
                minRepDuration: Double = 0.35,
                minDwellFrames: Int = 3,
                allowedSides: Set<ActivitySide> = []) throws {
        var config = STRepConfig(
            maxGap: maxGap,
            maxOcclusionDuration: maxOcclusionDuration,
            minRepDuration: minRepDuration,
            minDwellFrames: UInt32(max(1, minDwellFrames)),
            allowedSides: Self.encodeSides(allowedSides)
        )
        var rawRule = customRule.rawCoreRule
        guard st_rep_init_custom(&raw, &rawRule, &config) else {
            throw CustomRepRuleError.invalidRule
        }
    }

    public var activity: ActivityKind {
        ActivityKind(raw.activity)
    }

    public var isUsingCustomRule: Bool {
        raw.hasCustomRule
    }

    public var reps: Int {
        Int(raw.reps)
    }

    public mutating func setActivity(_ activity: ActivityKind) {
        st_rep_set_activity(&raw, activity.rawCoreKind)
    }

    public mutating func setCustomRule(_ rule: CustomRepRule) throws {
        var rawRule = rule.rawCoreRule
        guard st_rep_set_custom_rule(&raw, &rawRule) else {
            throw CustomRepRuleError.invalidRule
        }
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

private extension Joint {
    var ruleJSONName: String {
        switch self {
        case .leftShoulder: return "leftShoulder"
        case .leftElbow: return "leftElbow"
        case .leftWrist: return "leftWrist"
        case .leftHip: return "leftHip"
        case .leftKnee: return "leftKnee"
        case .leftAnkle: return "leftAnkle"
        case .rightShoulder: return "rightShoulder"
        case .rightElbow: return "rightElbow"
        case .rightWrist: return "rightWrist"
        case .rightHip: return "rightHip"
        case .rightKnee: return "rightKnee"
        case .rightAnkle: return "rightAnkle"
        case .nose: return "nose"
        case .neck: return "neck"
        case .root: return "root"
        case .leftEye: return "leftEye"
        case .rightEye: return "rightEye"
        case .leftEar: return "leftEar"
        case .rightEar: return "rightEar"
        }
    }

    static func fromRuleJSONName(_ name: String) -> Joint? {
        switch name {
        case "leftShoulder", "LEFT_SHOULDER": return .leftShoulder
        case "leftElbow", "LEFT_ELBOW": return .leftElbow
        case "leftWrist", "LEFT_WRIST": return .leftWrist
        case "leftHip", "LEFT_HIP": return .leftHip
        case "leftKnee", "LEFT_KNEE": return .leftKnee
        case "leftAnkle", "LEFT_ANKLE": return .leftAnkle
        case "rightShoulder", "RIGHT_SHOULDER": return .rightShoulder
        case "rightElbow", "RIGHT_ELBOW": return .rightElbow
        case "rightWrist", "RIGHT_WRIST": return .rightWrist
        case "rightHip", "RIGHT_HIP": return .rightHip
        case "rightKnee", "RIGHT_KNEE": return .rightKnee
        case "rightAnkle", "RIGHT_ANKLE": return .rightAnkle
        case "nose", "NOSE": return .nose
        case "neck", "NECK": return .neck
        case "root", "ROOT": return .root
        case "leftEye", "LEFT_EYE": return .leftEye
        case "rightEye", "RIGHT_EYE": return .rightEye
        case "leftEar", "LEFT_EAR": return .leftEar
        case "rightEar", "RIGHT_EAR": return .rightEar
        default: return nil
        }
    }
}
