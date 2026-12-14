/// Diagnostics are heuristic scores in 0...1. Predictions never contribute.
public struct PoseQuality: Sendable {
    public enum Issue: Hashable, Sendable {
        case missing, outsideInterior, lowConfidence, suspectBend, jump, excessiveSpeed, unusualProportion
    }

    public struct Assessment: Sendable {
        public let score: Double
        public let issues: Set<Issue>
    }

    public enum DisplayPoint: Sendable {
        case smoothed(Sample)
        case predicted(x: Double, y: Double, age: Double)
    }

    public let joints: [Joint: Assessment]
    public let score: Double
    public let display: [Joint: DisplayPoint]
    /// Median segment length divided by same-side shoulder-to-hip distance.
    /// Keyed by the distal joint (elbow, wrist, knee or ankle).
    public let proportions: [Joint: Double]
}

/// One instance per SubjectTracker stream. Pass every result, including misses.
public struct PoseQualityAnalyzer: Sendable {
    private struct Observation: Sendable {
        let sample: Sample
        let time: Double
        var velocity: (x: Double, y: Double)?
        var arm: Sample?
        var armVelocity: (x: Double, y: Double)?
    }

    private struct Calibration: Sendable {
        var ratios: [Double] = []
        var median: Double? {
            guard ratios.count >= 9 else { return nil }
            return ratios.sorted()[ratios.count / 2]
        }
        mutating func record(_ ratio: Double) {
            if ratios.count == 31 { ratios.removeFirst() }
            ratios.append(ratio)
        }
    }

    private static let sides: [[Joint]] = [
        [.leftShoulder, .leftElbow, .leftWrist, .leftHip, .leftKnee, .leftAnkle],
        [.rightShoulder, .rightElbow, .rightWrist, .rightHip, .rightKnee, .rightAnkle]
    ]
    public static let bodyJoints = Set(sides.flatMap { $0 })
    private let required: Set<Joint>
    private var calibration: [Joint: Calibration] = [:]
    private var history: [Joint: Observation] = [:]
    private var smoother = DisplaySmoother()
    private var lock: UInt64?
    private var lastTime: Double?
    private var width = 0.0
    private var height = 0.0

    /// Choose the visible side or exercise-specific joints to score.
    public init(scoring joints: Set<Joint> = PoseQualityAnalyzer.bodyJoints) {
        required = joints.isEmpty ? Self.bodyJoints : joints
    }

    public mutating func reset() { self = Self(scoring: required) }

    private func distance(_ a: Sample, _ b: Sample) -> Double {
        let x = (a.x - b.x) * width / height
        let y = a.y - b.y
        return (x * x + y * y).squareRoot()
    }

    public mutating func update(_ result: TrackingResult, interior: Region) -> PoseQuality {
        guard result.usable, let pose = result.pose, let id = result.lockID,
              pose.timestamp.isFinite, pose.width > 0, pose.height > 0,
              pose.width.isFinite, pose.height.isFinite else {
            reset()
            let missing = PoseQuality.Assessment(score: 0, issues: [.missing])
            return PoseQuality(joints: Dictionary(uniqueKeysWithValues: Joint.allCases.map { ($0, missing) }),
                               score: 0, display: [:], proportions: [:])
        }
        let time = pose.timestamp
        let previousTime = lastTime
        let dt = time - (previousTime ?? time)
        if result.state == .acquired || lock != id || width != pose.width || height != pose.height
            || dt <= 0 || dt > 0.15 {
            reset()
        }
        lock = id
        width = pose.width
        height = pose.height
        lastTime = time

        var issues: [Joint: Set<PoseQuality.Issue>] = [:]
        var visible: [Joint: Sample] = [:]
        for joint in Joint.allCases {
            guard let sample = pose[joint] else {
                issues[joint] = [.missing]
                continue
            }
            guard sample.confidence.isFinite, interior.contains(sample) else {
                issues[joint] = [sample.confidence < 0.3 ? .lowConfidence : .outsideInterior]
                continue
            }
            visible[joint] = sample
            if result.suspectBends.contains(joint) { issues[joint] = [.suspectBend] }
            guard let prior = history[joint], time - prior.time <= 0.15 else { continue }
            let travel = distance(sample, prior.sample)
            // Image heights. Ignore small high-frequency detector noise.
            if travel > 0.35 { issues[joint, default: []].insert(.jump) }
            if travel > 0.05 && travel > 5 * (time - prior.time) {
                issues[joint, default: []].insert(.excessiveSpeed)
            }
        }

        for side in Self.sides {
            let shoulder = side[0], hip = side[3]
            guard let a = visible[shoulder], let b = visible[hip],
                  issues[shoulder] == nil, issues[hip] == nil,
                  min(a.confidence, b.confidence) >= 0.7 else { continue }
            let torso = distance(a, b)
            guard torso >= 0.05 else { continue }
            for i in [1, 2, 4, 5] {
                let parent = side[i - 1], joint = side[i]
                guard let p = visible[parent], let q = visible[joint],
                      issues[parent] == nil, issues[joint] == nil else { continue }
                let ratio = distance(p, q) / torso
                if let baseline = calibration[joint]?.median,
                   ratio < baseline * 0.4 || ratio > baseline * 1.8 {
                    issues[joint] = [.unusualProportion]
                } else if min(p.confidence, q.confidence) >= 0.7 && ratio >= 0.1 && ratio <= 2 {
                    calibration[joint, default: Calibration()].record(ratio)
                }
            }
        }

        // Align a missing wrist to the upper arm when both endpoints
        // are still observed. Only use unflagged measurements.
        func armCenter(_ joint: Joint) -> Sample? {
            guard joint == .leftWrist || joint == .rightWrist else { return nil }
            let shoulder: Joint = joint == .leftWrist ? .leftShoulder : .rightShoulder
            let elbow: Joint = joint == .leftWrist ? .leftElbow : .rightElbow
            guard issues[shoulder] == nil, issues[elbow] == nil,
                  let a = visible[shoulder], let b = visible[elbow],
                  min(a.confidence, b.confidence) >= 0.7 else { return nil }
            return Sample(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2,
                          confidence: min(a.confidence, b.confidence))
        }

        var display = smoother.update(result, interior: interior, excluding: Set(issues.keys))
            .mapValues { PoseQuality.DisplayPoint.smoothed($0) }
        var assessments: [Joint: PoseQuality.Assessment] = [:]
        for joint in Joint.allCases {
            let flags = issues[joint] ?? []
            let score = flags.isEmpty ? min(1, Double(visible[joint]?.confidence ?? 0)) : 0
            assessments[joint] = .init(score: score, issues: flags)
            let prior = history[joint]
            if let sample = visible[joint], flags.isEmpty {
                var velocity: (Double, Double)?
                if let prior, prior.time == previousTime,
                   min(sample.confidence, prior.sample.confidence) >= 0.7 {
                    velocity = ((sample.x - prior.sample.x) / dt, (sample.y - prior.sample.y) / dt)
                }
                var observation = Observation(sample: sample, time: time, velocity: velocity)
                observation.arm = armCenter(joint)
                if velocity != nil, let current = observation.arm, let previous = prior?.arm {
                    observation.armVelocity = ((current.x - previous.x) / dt, (current.y - previous.y) / dt)
                }
                history[joint] = observation
            } else if flags == [.missing], let prior, let velocity = prior.velocity {
                // Absolute age since the last observation. Never chain predictions.
                let age = time - prior.time
                var x = prior.sample.x + age * velocity.x
                var y = prior.sample.y + age * velocity.y
                if let arm = prior.arm, let speed = prior.armVelocity, let current = armCenter(joint),
                   distance(current, arm) > 0 {
                    // Follow measured translation and damp the residual swing.
                    x = prior.sample.x + current.x - arm.x + 0.4 * age * (velocity.x - speed.x)
                    y = prior.sample.y + current.y - arm.y + 0.4 * age * (velocity.y - speed.y)
                }
                let candidate = Sample(x: x, y: y, confidence: prior.sample.confidence)
                if age <= 0.10, interior.contains(prior.sample), interior.contains(candidate),
                   distance(candidate, prior.sample) <= 0.08 {
                    display[joint] = .predicted(x: x, y: y, age: age)
                } else {
                    history[joint] = nil
                }
            } else if flags.contains(.outsideInterior) || flags.contains(.lowConfidence) {
                history[joint] = nil
            } else {
                // Keep the last good position for jump checks only.
                history[joint]?.velocity = nil
            }
        }
        let total = required.reduce(0.0) { $0 + (assessments[$1]?.score ?? 0) }
        return PoseQuality(joints: assessments, score: total / Double(required.count),
                           display: display, proportions: calibration.compactMapValues(\.median))
    }
}
