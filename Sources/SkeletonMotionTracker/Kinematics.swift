import Foundation
import TrackerCore

/// Primary joint channels tracked by `KinematicsAnalyzer`.
public enum KinematicsJoint: Int, CaseIterable, Hashable, Equatable, Sendable {
    case leftElbow = 0
    case rightElbow = 1
    case leftKnee = 2
    case rightKnee = 3
    case leftShoulder = 4
    case rightShoulder = 5
    case leftHip = 6
    case rightHip = 7
}

/// Bilateral left/right joint pairs tracked for symmetry.
public enum SymmetryPair: Int, CaseIterable, Hashable, Equatable, Sendable {
    case elbow = 0
    case knee = 1
    case shoulder = 2
    case hip = 3
}

/// Per-joint angle and angular velocity snapshot (nil when missing or suspectBends-flagged).
public struct JointKinematics: Equatable, Sendable {
    public let angleDeg: Double?
    public let velocityDegPerSec: Double?

    public init(angleDeg: Double?, velocityDegPerSec: Double?) {
        self.angleDeg = angleDeg
        self.velocityDegPerSec = velocityDegPerSec
    }
}

/// Per-pair left/right bilateral symmetry snapshot.
public struct PairSymmetry: Equatable, Sendable {
    public let angleDiffDeg: Double?
    public let score: Double?

    public init(angleDiffDeg: Double?, score: Double?) {
        self.angleDiffDeg = angleDiffDeg
        self.score = score
    }
}

/// Jump / airborne flight-time metrics (height = g * t^2 / 8, camera-distance independent).
public struct JumpMetrics: Equatable, Sendable {
    public let isAirborne: Bool
    public let justLanded: Bool
    public let jumpCount: Int
    public let currentAirborneSec: Double
    public let lastAirborneSec: Double?
    public let lastJumpHeightMeters: Double?

    public init(isAirborne: Bool,
                justLanded: Bool,
                jumpCount: Int,
                currentAirborneSec: Double,
                lastAirborneSec: Double?,
                lastJumpHeightMeters: Double?) {
        self.isAirborne = isAirborne
        self.justLanded = justLanded
        self.jumpCount = jumpCount
        self.currentAirborneSec = currentAirborneSec
        self.lastAirborneSec = lastAirborneSec
        self.lastJumpHeightMeters = lastJumpHeightMeters
    }
}

/// Configuration for `KinematicsAnalyzer`.
public struct KinematicsConfig: Equatable, Sendable {
    public let maxGap: Double
    public let takeoffLiftRatio: Double
    public let landingToleranceRatio: Double
    public let minHipLiftRatio: Double
    public let minAirborneSec: Double
    public let maxAirborneSec: Double

    public init(maxGap: Double = 0.15,
                takeoffLiftRatio: Double = 0.12,
                landingToleranceRatio: Double = 0.06,
                minHipLiftRatio: Double = 0.04,
                minAirborneSec: Double = 0.12,
                maxAirborneSec: Double = 1.50) {
        self.maxGap = maxGap
        self.takeoffLiftRatio = takeoffLiftRatio
        self.landingToleranceRatio = landingToleranceRatio
        self.minHipLiftRatio = minHipLiftRatio
        self.minAirborneSec = minAirborneSec
        self.maxAirborneSec = maxAirborneSec
    }

    var rawCoreConfig: STKinematicsConfig {
        STKinematicsConfig(
            maxGap: maxGap,
            takeoffLiftRatio: takeoffLiftRatio,
            landingToleranceRatio: landingToleranceRatio,
            minHipLiftRatio: minHipLiftRatio,
            minAirborneSec: minAirborneSec,
            maxAirborneSec: maxAirborneSec
        )
    }
}

/// Per-frame output from `KinematicsAnalyzer`.
public struct KinematicsUpdate: Equatable, Sendable {
    public let validFrame: Bool
    public let joints: [KinematicsJoint: JointKinematics]
    public let symmetry: [SymmetryPair: PairSymmetry]
    public let overallSymmetry: Double?
    public let comX: Double?
    public let comY: Double?
    public let torsoHeightPx: Double?
    public let comVxTorsoPerSec: Double?
    public let comVyTorsoPerSec: Double?
    public let comSpeedTorsoPerSec: Double?
    public let jump: JumpMetrics

    public init(validFrame: Bool,
                joints: [KinematicsJoint: JointKinematics],
                symmetry: [SymmetryPair: PairSymmetry],
                overallSymmetry: Double?,
                comX: Double?,
                comY: Double?,
                torsoHeightPx: Double?,
                comVxTorsoPerSec: Double?,
                comVyTorsoPerSec: Double?,
                comSpeedTorsoPerSec: Double?,
                jump: JumpMetrics) {
        self.validFrame = validFrame
        self.joints = joints
        self.symmetry = symmetry
        self.overallSymmetry = overallSymmetry
        self.comX = comX
        self.comY = comY
        self.torsoHeightPx = torsoHeightPx
        self.comVxTorsoPerSec = comVxTorsoPerSec
        self.comVyTorsoPerSec = comVyTorsoPerSec
        self.comSpeedTorsoPerSec = comSpeedTorsoPerSec
        self.jump = jump
    }

    init(_ raw: STKinematicsState) {
        let angles: [Double] = [
            raw.jointAnglesDeg.0, raw.jointAnglesDeg.1, raw.jointAnglesDeg.2, raw.jointAnglesDeg.3,
            raw.jointAnglesDeg.4, raw.jointAnglesDeg.5, raw.jointAnglesDeg.6, raw.jointAnglesDeg.7,
        ]
        let vels: [Double] = [
            raw.jointVelocitiesDegPerSec.0, raw.jointVelocitiesDegPerSec.1,
            raw.jointVelocitiesDegPerSec.2, raw.jointVelocitiesDegPerSec.3,
            raw.jointVelocitiesDegPerSec.4, raw.jointVelocitiesDegPerSec.5,
            raw.jointVelocitiesDegPerSec.6, raw.jointVelocitiesDegPerSec.7,
        ]
        var jointMap: [KinematicsJoint: JointKinematics] = [:]
        jointMap.reserveCapacity(KinematicsJoint.allCases.count)
        for j in KinematicsJoint.allCases {
            jointMap[j] = JointKinematics(
                angleDeg: Self.opt(angles[j.rawValue]),
                velocityDegPerSec: Self.opt(vels[j.rawValue])
            )
        }

        let diffs: [Double] = [
            raw.pairAngleDiffDeg.0, raw.pairAngleDiffDeg.1,
            raw.pairAngleDiffDeg.2, raw.pairAngleDiffDeg.3,
        ]
        let scores: [Double] = [
            raw.pairSymmetry.0, raw.pairSymmetry.1,
            raw.pairSymmetry.2, raw.pairSymmetry.3,
        ]
        var symMap: [SymmetryPair: PairSymmetry] = [:]
        symMap.reserveCapacity(SymmetryPair.allCases.count)
        for p in SymmetryPair.allCases {
            symMap[p] = PairSymmetry(
                angleDiffDeg: Self.opt(diffs[p.rawValue]),
                score: Self.opt(scores[p.rawValue])
            )
        }

        self.validFrame = raw.validFrame
        self.joints = jointMap
        self.symmetry = symMap
        self.overallSymmetry = Self.opt(raw.overallSymmetry)
        self.comX = Self.opt(raw.comX)
        self.comY = Self.opt(raw.comY)
        self.torsoHeightPx = Self.opt(raw.torsoHeightPx)
        self.comVxTorsoPerSec = Self.opt(raw.comVxTorsoPerSec)
        self.comVyTorsoPerSec = Self.opt(raw.comVyTorsoPerSec)
        self.comSpeedTorsoPerSec = Self.opt(raw.comSpeedTorsoPerSec)
        self.jump = JumpMetrics(
            isAirborne: raw.isAirborne,
            justLanded: raw.justLanded,
            jumpCount: Int(raw.jumpCount),
            currentAirborneSec: raw.currentAirborneSec,
            lastAirborneSec: Self.opt(raw.lastAirborneSec),
            lastJumpHeightMeters: Self.opt(raw.lastJumpHeightMeters)
        )
    }

    private static func opt(_ v: Double) -> Double? {
        v.isFinite ? v : nil
    }
}

/// Sport-agnostic streaming kinematics analyzer for any tracked human movement.
/// Outputs 8 joint angles & angular velocities (deg/s), bilateral left/right symmetry,
/// torso-normalized center-of-mass velocity, and airborne jump flight-time / height metrics.
/// Respects `suspectBends` by withholding suspect elbow/knee readings without derivative spikes.
public struct KinematicsAnalyzer: Sendable {
    private var raw = STKinematicsAnalyzer()

    public init(config: KinematicsConfig = KinematicsConfig()) {
        var coreConfig = config.rawCoreConfig
        st_kinematics_init(&raw, &coreConfig)
    }

    public mutating func reset() {
        st_kinematics_reset(&raw)
    }

    public mutating func update(_ result: TrackingResult, interior: Region? = nil) -> KinematicsUpdate {
        guard result.usable, let pose = result.pose, let lockID = result.lockID else {
            return KinematicsUpdate(st_kinematics_update(&raw, nil, false))
        }
        return update(
            frame: pose,
            lockID: lockID,
            suspectBends: result.suspectBends,
            acquired: result.state == .acquired,
            interior: interior
        )
    }

    public mutating func update(frame: Frame,
                                lockID: UInt64?,
                                suspectBends: Set<Joint> = [],
                                acquired: Bool = false,
                                interior: Region? = nil) -> KinematicsUpdate {
        guard let lockID, lockID != 0 else {
            return KinematicsUpdate(st_kinematics_update(&raw, nil, false))
        }
        var sample = Self.makeSample(
            pose: frame,
            lockID: lockID,
            suspectBends: suspectBends,
            interior: interior
        )
        return KinematicsUpdate(st_kinematics_update(&raw, &sample, acquired))
    }

    private static func makeSample(pose: Frame,
                                   lockID: UInt64,
                                   suspectBends: Set<Joint>,
                                   interior: Region?) -> STActivitySample {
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
