import Foundation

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

    /// Replacement for an earlier missing display point, available only on return.
    public struct WristCorrection: Sendable {
        public let timestamp: Double
        public let x: Double
        public let y: Double
    }

    /// Joints tracked from a measured image patch.
    public let imagePredictions: Set<Joint>
    /// Joints whose emitted display prediction used the on-device model.
    public let temporalPredictions: Set<Joint>
    public let wristCorrections: [Joint: [WristCorrection]]
    public let joints: [Joint: Assessment]
    public let score: Double
    public let display: [Joint: DisplayPoint]
    /// Median segment length divided by same-side shoulder-to-hip distance.
    /// Keyed by the distal joint (elbow, wrist, knee or ankle).
    public let proportions: [Joint: Double]
}

/// One instance per SubjectTracker stream. Pass every result, including misses.
public struct PoseQualityAnalyzer: Sendable {
    /// Select using the active workout. A nil profile preserves generic behavior.
    public enum Exercise: String, Sendable { case squat, pushUp, bicepCurl }

    private let exercise: Exercise?

    private struct Observation: Sendable {
        let sample: Sample
        let time: Double
        var velocity: (x: Double, y: Double)?
        var anchors: Anchors?
        var anchorSpeed: Motion?
        var squatShoulder: Point?
        var stableGrip = false
        var patch: WristPatch?
        var offset = Point.zero
        var step, older: ArmStep?
        var gaps: [Gap]? = []
    }

    private typealias Point = SIMD2<Double>
    private struct Motion: Sendable {
        let torso: Point
        let elbow: Point
    }

    private struct Anchors: Sendable {
        let shoulder: Point
        let elbow, hip, farShoulder, farHip: Point?

        // Subtract before averaging. Losing one side must not shift the
        // torso center toward the side that remains visible.
        func delta(from other: Anchors, over dt: Double = 1) -> Motion {
            func change(_ a: Point?, _ b: Point?) -> Point? {
                guard let a, let b else { return nil }
                return a - b
            }
            let s = shoulder - other.shoulder
            let h = change(hip, other.hip) ?? s
            let back = (change(farShoulder, other.farShoulder) ?? s) + (change(farHip, other.farHip) ?? h)
            return Motion(torso: (s + h + back) / (4 * dt),
                          elbow: (change(elbow, other.elbow) ?? s) / dt)
        }
    }

    private struct Gap: Sendable {
        let time: Double
        let anchors: Anchors?
        let interior: Region
    }

    private struct ArmStep: Sendable {
        let shoulder, elbow, wrist: Point
        let duration: Double
    }

    // Three measured frames plus the current visible arm. All six basis
    // vectors are displacements per step. The model predicts their weights.
    private func temporal(_ last: Observation, _ current: Anchors, age: Double) -> Point? {
        guard let older = last.older, let recent = last.step, let start = last.anchors,
              let elbow = start.elbow, let hip = start.hip,
              let newElbow = current.elbow, let newHip = current.hip,
              (0.025...0.042).contains(recent.duration),
              abs(older.duration - recent.duration) <= 0.005 else { return nil }
        let steps = age / recent.duration
        guard (0.85...2.15).contains(steps), abs(steps - steps.rounded()) < 0.15 else { return nil }
        func length(_ v: Point) -> Double { hypot(v.x * width / height, v.y) }
        let scale = length(start.shoulder - hip)
        guard scale >= 0.05 else { return nil }
        let travel = newElbow - elbow
        let basis = [(current.shoulder - start.shoulder - travel) / steps,
                     (newHip - hip - travel) / steps,
                     recent.wrist - recent.elbow, older.wrist - older.elbow,
                     recent.shoulder - recent.elbow, travel / steps - recent.elbow]
        let features = basis.map { min(3, 10 * length($0) / scale) } + [steps - 1, 1]
        var residual = Point.zero
        for h in 0..<12 {
            var activation = 0.0
            for i in features.indices { activation += features[i] * WristWeights.hidden[i * 12 + h] }
            let weight = tanh(activation)
            for j in basis.indices {
                residual += basis[j] * (weight * WristWeights.output[h * 6 + j])
            }
        }
        return travel + steps * residual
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
    private let tcn: WristTCN?
    private var window = SkeletonWindow()
    private let temporalWrist: Bool
    private let required: Set<Joint>
    private var calibration: [Joint: Calibration] = [:]
    private var history: [Joint: Observation] = [:]
    private var smoother = DisplaySmoother()
    private var lock: UInt64?
    private var lastTime: Double?
    private var width = 0.0
    private var height = 0.0

    /// Choose the visible side or exercise-specific joints to score.
    /// Enable experimental on-device inference for short wrist gaps near 30 fps.
    public init(scoring joints: Set<Joint> = PoseQualityAnalyzer.bodyJoints, temporalWrist: Bool = false,
                tcn: WristTCN? = nil, exercise: Exercise? = nil) {
        self.exercise = exercise
        self.tcn = exercise == .squat ? nil : tcn
        self.temporalWrist = temporalWrist && tcn == nil && exercise == nil
        required = joints.isEmpty ? Self.bodyJoints : joints
    }

    public mutating func reset() { self = Self(scoring: required, temporalWrist: temporalWrist, tcn: tcn, exercise: exercise) }

    private func distance(_ a: Sample, _ b: Sample) -> Double {
        let x = (a.x - b.x) * width / height
        let y = a.y - b.y
        return (x * x + y * y).squareRoot()
    }

    // Project in pixel space. A swing changes the angle more than the
    // length of a forearm. Avoid unstable directions on short segments.
    private func tangent(_ motion: Point, along arm: Point) -> Point {
        let aspect = width / height
        let normal = Point(-arm.y, arm.x * aspect)
        let squared = normal.x * normal.x + normal.y * normal.y
        guard squared > 0.0001 else { return .zero }
        let scale = (normal.x * motion.x * aspect + normal.y * motion.y) / squared
        return scale * Point(normal.x / aspect, normal.y)
    }

    // Delayed display only. Fit the two observed endpoints, then account
    // for torso and elbow deviations from their straight-line paths.
    private func repair(_ gaps: [Gap], from start: Observation,
                        to end: Observation) -> [PoseQuality.WristCorrection] {
        let duration = end.time - start.time
        let origin = Point(start.sample.x, start.sample.y)
        let travel = Point(end.sample.x, end.sample.y) - origin
        return gaps.compactMap { gap in
            let age = gap.time - start.time
            let fraction = age / duration
            let line = travel * fraction
            var offset = line
            if let a = start.anchors, let b = end.anchors, let middle = gap.anchors {
                let actual = middle.delta(from: a)
                let total = b.delta(from: a)
                offset += 0.4 * (actual.torso - fraction * total.torso)
                offset += 0.33 * (actual.elbow - fraction * total.elbow)
                if let speed = start.velocity, let initial = start.anchorSpeed {
                    offset += 0.15 * (age * Point(speed.x, speed.y) - line)
                    offset -= 0.05 * (age * initial.elbow - fraction * total.elbow)
                }
            }
            let p = origin + offset
            let candidate = Sample(x: p.x, y: p.y, confidence: end.sample.confidence)
            // Endpoints are measured. Limit deviations from interpolation.
            let linear = Sample(x: origin.x + line.x, y: origin.y + line.y, confidence: 1)
            guard gap.interior.contains(candidate), distance(linear, candidate) <= 0.08 else { return nil }
            return .init(timestamp: gap.time, x: p.x, y: p.y)
        }
    }

    public mutating func update(_ result: TrackingResult, interior: Region) -> PoseQuality {
        update(result, interior: interior, luminance: nil, bytesPerRow: 0)
    }

    /// Upright 8-bit luma, same pixel dimensions and orientation as the pose.
    /// Pixels are borrowed for this call only. Image results are display-only.
    public mutating func update(_ result: TrackingResult, interior: Region,
                                luminance: UnsafeBufferPointer<UInt8>?, bytesPerRow: Int) -> PoseQuality {
        guard result.usable, let pose = result.pose, let id = result.lockID,
              pose.timestamp.isFinite, pose.width > 0, pose.height > 0,
              pose.width.isFinite, pose.height.isFinite else {
            reset()
            let missing = PoseQuality.Assessment(score: 0, issues: [.missing])
            return PoseQuality(imagePredictions: [], temporalPredictions: [], wristCorrections: [:], joints: Dictionary(uniqueKeysWithValues: Joint.allCases.map { ($0, missing) }),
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

        func point(_ sample: Sample) -> Point { Point(sample.x, sample.y) }
        func anchors(_ joint: Joint) -> Anchors? {
            guard joint == .leftWrist || joint == .rightWrist else { return nil }
            let left = joint == .leftWrist
            func reliable(_ key: Joint) -> Point? {
                guard issues[key] == nil, let s = visible[key], s.confidence >= 0.7 else { return nil }
                return point(s)
            }
            guard let shoulder = reliable(left ? .leftShoulder : .rightShoulder) else { return nil }
            return Anchors(shoulder: shoulder, elbow: reliable(left ? .leftElbow : .rightElbow),
                           hip: reliable(left ? .leftHip : .rightHip),
                           farShoulder: reliable(left ? .rightShoulder : .leftShoulder),
                           farHip: reliable(left ? .rightHip : .leftHip))
        }

        // A bar or forward grip often translates with the upper body.
        // Require two consecutive measured offsets before bridging a gap.
        func squatShoulder(_ joint: Joint) -> Point? {
            guard exercise == .squat, joint == .leftWrist || joint == .rightWrist else { return nil }
            let key: Joint = joint == .leftWrist ? .leftShoulder : .rightShoulder
            guard issues[key] == nil, let shoulder = visible[key], shoulder.confidence >= 0.45 else { return nil }
            return point(shoulder)
        }

        if tcn != nil || exercise == .pushUp {
            window.append(visible.filter { issues[$0.key] == nil }, at: time)
        }
        var imagePredictions = Set<Joint>()
        var inferred = Set<Joint>()
        var corrections: [Joint: [PoseQuality.WristCorrection]] = [:]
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
                observation.anchors = anchors(joint)
                if let shoulder = squatShoulder(joint), sample.confidence >= 0.45 {
                    observation.squatShoulder = shoulder
                    if let prior, prior.time == previousTime, let previous = prior.squatShoulder, dt <= 0.06 {
                        let drift = (point(sample) - shoulder) - (point(prior.sample) - previous)
                        observation.stableGrip = hypot(drift.x * width / height, drift.y) <= 0.035
                    }
                }
                if velocity != nil, let current = observation.anchors, let previous = prior?.anchors {
                    observation.anchorSpeed = current.delta(from: previous, over: dt)
                    if temporalWrist, let prior, let a = current.elbow, let b = previous.elbow {
                        observation.older = prior.step
                        observation.step = ArmStep(shoulder: current.shoulder - previous.shoulder,
                                                   elbow: a - b, wrist: point(sample) - point(prior.sample),
                                                   duration: dt)
                    }
                }
                if let prior, let gaps = prior.gaps, !gaps.isEmpty,
                   min(sample.confidence, prior.sample.confidence) >= 0.7,
                   time - prior.time <= 0.1 + 1e-9 {
                    corrections[joint] = repair(gaps, from: prior, to: observation)
                }
                if joint == .leftWrist || joint == .rightWrist {
                    if let luminance, sample.confidence >= 0.45 {
                        observation.patch = WristPatch(pixels: luminance, stride: bytesPerRow, frame: pose, sample: sample)
                    }
                    // Vision sometimes shortens an upright forearm near the bar.
                    // Only adjust the display, never measured joints or confidence.
                    let left = joint == .leftWrist
                    let elbow: Joint = left ? .leftElbow : .rightElbow
                    let hip: Joint = left ? .leftHip : .rightHip
                    if let shoulder = observation.squatShoulder, issues[elbow] == nil, issues[hip] == nil,
                       let e = visible[elbow], let h = visible[hip], min(e.confidence, h.confidence) >= 0.45,
                       case .smoothed(let smooth) = display[joint] {
                        let torso = hypot((shoulder.x - h.x) * width / height, shoulder.y - h.y)
                        let arm = point(sample) - point(e)
                        if torso >= 0.05, abs(arm.x) * width / height < 0.18 * torso,
                           -arm.y > 0.20 * torso, -arm.y < 0.55 * torso,
                           abs(sample.y - shoulder.y) < 0.20 * torso {
                            let offset = 0.20 * arm
                            let adjusted = Sample(x: smooth.x + offset.x, y: smooth.y + offset.y, confidence: smooth.confidence)
                            if interior.contains(adjusted), distance(adjusted, smooth) <= 0.04 {
                                observation.offset = offset
                                display[joint] = .smoothed(adjusted)
                            }
                        }
                    }
                }
                let activePrior = prior.flatMap { time - $0.time <= 0.15 ? $0 : nil }
                let steppedAcrossGap = activePrior.map {
                    $0.time != previousTime && distance(sample, $0.sample) > max(0.05, 5 * dt)
                } ?? false
                if (activePrior != nil && !steppedAcrossGap) || sample.confidence >= 0.50 {
                    history[joint] = observation
                }
            } else if flags == [.missing], let prior {
                // Absolute age since the last observation. Never chain predictions.
                let age = time - prior.time
                let current = anchors(joint)
                if joint == .leftWrist || joint == .rightWrist {
                    if let gaps = prior.gaps, gaps.count < 2, age <= 0.10,
                       interior.contains(prior.sample), prior.sample.confidence >= 0.7 {
                        history[joint]?.gaps?.append(Gap(time: time, anchors: current, interior: interior))
                    } else {
                        history[joint]?.gaps = nil
                    }
                }
                if exercise == .pushUp, age <= 0.08,
                   let contact = window.contact(joint, aspect: width / height) {
                    let candidate = Sample(x: contact.x, y: contact.y, confidence: prior.sample.confidence)
                    if interior.contains(candidate), distance(candidate, prior.sample) <= 0.04 {
                        display[joint] = .predicted(x: contact.x, y: contact.y, age: age)
                        continue
                    }
                }
                if prior.stableGrip, age <= 0.08, let start = prior.squatShoulder,
                   let current = squatShoulder(joint) {
                    let position = point(prior.sample) + (current - start)
                    let candidate = Sample(x: position.x, y: position.y, confidence: prior.sample.confidence)
                    if interior.contains(prior.sample), interior.contains(candidate),
                       distance(candidate, prior.sample) <= 0.08 {
                        display[joint] = .predicted(x: position.x, y: position.y, age: age)
                    } else {
                        history[joint]?.patch = nil
                        history[joint]?.stableGrip = false
                    }
                    continue
                }
                guard let velocity = prior.velocity else { continue }
                var movement = age * Point(velocity.x, velocity.y)
                if let start = prior.anchors, let speed = prior.anchorSpeed, let current {
                    let observed = current.delta(from: start)
                    if observed.torso != .zero || observed.elbow != .zero {
                        // Blend elbow motion with torso translation. Damp the
                        // wrist velocity relative to the previously moving body.
                        let swing = start.elbow.map {
                            tangent(movement - age * speed.elbow, along: point(prior.sample) - $0)
                        } ?? .zero
                        movement = 0.35 * (movement - age * speed.torso) + 0.2 * swing
                        movement += 0.4 * observed.torso + 0.6 * observed.elbow
                    }
                }
                var usedModel = false
                let aspect = width / height
                let support = exercise == .pushUp && window.planted(joint, aspect: aspect, pushUp: true)
                let estimate = !support
                    ? tcn.flatMap { window.movement(for: joint, aspect: aspect, model: $0) }
                      ?? (temporalWrist ? current.flatMap { temporal(prior, $0, age: age) } : nil)
                    : nil
                if let estimate {
                    let proposed = prior.sample
                    let x = proposed.x + estimate.x
                    let y = proposed.y + estimate.y
                    let point = Sample(x: x, y: y, confidence: proposed.confidence)
                    if interior.contains(point), distance(point, proposed) <= 0.08 {
                        movement = tcn == nil ? (movement + estimate) * 0.5 : estimate
                        usedModel = true
                    }
                }
                // Hold horizontal position on the floor. Retain some
                // vertical movement for detector drift in the support pose.
                if support { movement = Point(0, 0.3 * movement.y) }
                if exercise == nil && tcn != nil && window.planted(joint, aspect: aspect) { movement *= 0.2 }
                let x = prior.sample.x + movement.x
                let y = prior.sample.y + movement.y
                let candidate = Sample(x: x, y: y, confidence: prior.sample.confidence)
                if age <= 0.10, interior.contains(prior.sample), interior.contains(candidate),
                   distance(candidate, prior.sample) <= 0.08 {
                    if usedModel { inferred.insert(joint) }
                    display[joint] = .predicted(x: x, y: y, age: age)
                } else {
                    // Stop extrapolation. Keep measured endpoints for the
                    // separate, bounded return-time interpolation.
                    history[joint]?.patch = nil
                    history[joint]?.stableGrip = false
                    history[joint]?.squatShoulder = nil
                    history[joint]?.velocity = nil
                }
            } else if flags.contains(.outsideInterior) || flags.contains(.lowConfidence) {
                history[joint] = nil
            } else {
                // Keep the last good position for jump checks only.
                history[joint]?.patch = nil
                history[joint]?.stableGrip = false
                history[joint]?.squatShoulder = nil
                history[joint]?.velocity = nil
                history[joint]?.gaps = nil
            }
        }
        for joint in [Joint.leftWrist, .rightWrist] {
            guard issues[joint] == [.missing], let prior = history[joint] else { continue }
            let age = time - prior.time
            guard age > 0, age <= 0.08, interior.contains(prior.sample) else { continue }
            var movement: Point?
            if case .predicted(let x, let y, _) = display[joint] {
                movement = Point(x, y) - point(prior.sample)
            }
            var matched = false
            // A planted hand already has a motion estimate. A moving
            // sleeve in the patch can otherwise displace it.
            if exercise != .pushUp || movement == nil,
               let patch = prior.patch, let luminance,
               let motion = patch.match(luminance, stride: bytesPerRow, near: movement ?? .zero) {
                movement = motion
                matched = true
            }
            guard let movement, matched || prior.offset != .zero else { continue }
            let position = point(prior.sample) + movement + prior.offset
            let candidate = Sample(x: position.x, y: position.y, confidence: prior.sample.confidence)
            if interior.contains(candidate), distance(candidate, prior.sample) <= 0.08 {
                display[joint] = .predicted(x: position.x, y: position.y, age: age)
                if matched {
                    imagePredictions.insert(joint)
                    inferred.remove(joint)
                }
            }
        }
        let total = required.reduce(0.0) { $0 + (assessments[$1]?.score ?? 0) }
        return PoseQuality(imagePredictions: imagePredictions, temporalPredictions: inferred, wristCorrections: corrections, joints: assessments, score: total / Double(required.count),
                           display: display, proportions: calibration.compactMapValues(\.median))
    }
}
