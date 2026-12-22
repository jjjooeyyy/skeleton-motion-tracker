import Foundation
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

    // A strong shoulder can support a less certain hip for a precise tap.
    // Keep these segments shared by the overlay and hit testing.
    fileprivate func tapSegments(in interior: Region) -> [(Sample, Sample, Double)] {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return [] }
        return [(Joint.leftShoulder, Joint.leftHip), (.rightShoulder, .rightHip)].compactMap { a, b in
            guard let shoulder = self[a], let hip = self[b],
                  interior.contains(shoulder), interior.contains(hip),
                  hypot((hip.x - shoulder.x) * width / height, hip.y - shoulder.y) >= 0.045
            else { return nil }
            if min(shoulder.confidence, hip.confidence) >= 0.45 { return (shoulder, hip, 0.40) }
            guard shoulder.confidence >= 0.50, hip.confidence >= 0.30,
                  shoulder.confidence + hip.confidence >= 0.90 else { return nil }
            return (shoulder, hip, 0.20)
        }
    }

    /// Candidate torso midpoints. Overlap and tracker quality can still veto a tap.
    public func tapAnchors(in interior: Region) -> [Sample] {
        tapSegments(in: interior).map { a, b, _ in
            Sample(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, confidence: min(a.confidence, b.confidence))
        }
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

public struct Region: Sendable {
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
    /// Isolated push-up shoulder outlier omitted from pose. No substitute measurement.
    public internal(set) var rejectedShoulder: Joint? = nil
}

public struct SubjectTracker: Sendable {
    public static var lossGrace: Double { st_loss_grace() }
    private var lock = STLock()
    private var generation: UInt64 = 0

    fileprivate let acquisitionExercise: PoseQualityAnalyzer.Exercise?
    private var exerciseAcquisition = ExerciseAcquisition()
    private var shoulders = ShoulderHistory()
    private var sawCrowd = false
    private var tappedPushUp = false

    // During a long push-up gap, require the same planted hand plus
    // corroborating shoulder and hip or opposite hand. No size-based reseed.
    private func supportedReturn(_ frame: Frame, inside region: Region) -> Bool {
        let reference = Frame(raw: lock.previous)
        guard frame.width == reference.width, frame.height == reference.height else { return false }
        func near(_ joint: Joint, _ limit: Double) -> Bool {
            guard let a = reference[joint], let b = frame[joint],
                  region.contains(a), region.contains(b) else { return false }
            return hypot((a.x - b.x) * frame.width / frame.height, a.y - b.y) <= limit
        }
        let left = near(.leftWrist, 0.04), right = near(.rightWrist, 0.04)
        return (left && near(.leftShoulder, 0.12) && (right || near(.leftHip, 0.08))) ||
               (right && near(.rightShoulder, 0.12) && (left || near(.rightHip, 0.08)))
    }

    private static func stableSupport(_ prior: Frame, _ current: Frame, _ region: Region) -> Bool {
        guard prior.width == current.width, prior.height == current.height else { return false }
        for (shoulder, wrist) in [(Joint.leftShoulder, Joint.leftWrist), (.rightShoulder, .rightWrist)] {
            guard let a = prior[shoulder], let b = current[shoulder],
                  let u = prior[wrist], let v = current[wrist],
                  [a, b, u, v].allSatisfy({ region.contains($0) && $0.confidence >= 0.7 }),
                  u.y > a.y, v.y > b.y,
                  hypot((u.x - v.x) * prior.width, (u.y - v.y) * prior.height) <= 0.02 * prior.height,
                  hypot((a.x - b.x) * prior.width, (a.y - b.y) * prior.height) <= 0.04 * prior.height
            else { return false }
        }
        return true
    }

    /// Use exercise motion to choose a subject when several people are
    /// visible before acquisition. A solo subject acquires as usual.
    public init(acquisitionExercise: PoseQualityAnalyzer.Exercise? = nil) {
        self.acquisitionExercise = acquisitionExercise
    }

    public mutating func select(_ frames: [Frame], requiring landmarks: [Landmark],
                                crop: Region, interior: Region, at now: Double) -> Int? {
        track(frames, requiring: landmarks, crop: crop, interior: interior, at: now).detectionIndex
    }

    /// A lock may survive a miss. Only a current match has a pose.
    public mutating func track(_ frames: [Frame], requiring landmarks: [Landmark],
                               crop: Region, interior: Region, at now: Double) -> TrackingResult {
        let held = lock.matchedJoints != 0
        var decision = STDecision()
        var seedIndex: Int?
        if let exercise = acquisitionExercise, !held, now.isFinite {
            if exercise == .pushUp, frames.count == 1, !tappedPushUp,
               ExerciseAcquisition.uprightObserver(frames[0], inside: interior) {
                return TrackingResult(state: .searching, reason: .ambiguous, lockID: nil,
                                      detectionIndex: nil, pose: nil, usable: false, complete: false,
                                      swapped: false, suspectBends: [])
            }
            if frames.count > 1 { sawCrowd = true }
            let confirmStance = exercise == .pushUp && !tappedPushUp && frames.count == 1 &&
                ExerciseAcquisition.needsStanceConfirmation(frames[0], inside: interior)
            if (sawCrowd || confirmStance) && !frames.isEmpty {
                guard let seed = exerciseAcquisition.choose(frames, exercise: exercise, inside: interior, at: now) else {
                    return TrackingResult(state: .searching, reason: .ambiguous, lockID: nil,
                                          detectionIndex: nil, pose: nil, usable: false, complete: false,
                                          swapped: false, suspectBends: [])
                }
                seedIndex = seed
            }
        }
        let elapsed = now - lock.lastUsableAt
        let extended = tappedPushUp && held && lock.hasUsableTime && elapsed >= Self.lossGrace
        let saved = extended ? lock : nil
        let returns = extended ? frames.indices.filter { supportedReturn(frames[$0], inside: interior) } : []
        let inputs = seedIndex.map { [frames[$0].raw] } ?? frames.map(\.raw)
        let required = landmarks.map(\.rawValue)
        // A foreshortened hip can jump across the shoulders as the chest
        // descends. Retry only a solo auto lock with both planted arms intact.
        let prior = lock
        var index = st_select_detailed(&lock, inputs, inputs.count, required, required.count,
                                       crop.raw, interior.raw, now, &decision)
        if decision.reason == ST_GEOMETRY_REJECTED, acquisitionExercise == .pushUp,
           !tappedPushUp, held, frames.count == 1, prior.hasUsableTime,
           elapsed > 0, elapsed <= 0.05, now - prior.neighborAt > 0.30 || prior.neighborAt == 0 {
            let previous = Frame(raw: prior.previous)
            let current = frames[0]
            if Self.stableSupport(previous, current, interior) {
                var retry = prior
                for joint in [Joint.leftHip, .rightHip] where (previous[joint]?.confidence ?? 0) < 0.45 {
                    retry.matchedJoints &= ~(1 << joint.rawValue)
                }
                var candidate = STDecision()
                if retry.matchedJoints != prior.matchedJoints,
                   st_select_detailed(&retry, inputs, 1, required, required.count,
                                      crop.raw, interior.raw, now, &candidate) == 0,
                   candidate.usable, !candidate.swapped {
                    lock = retry
                    decision = candidate
                    index = 0
                }
            }
        }
        // Keep all crowd checks. Only commit a usable match that also
        // uniquely satisfies the planted-hand constraint.
        if let saved, decision.reason != ST_INVALID_INPUT,
           elapsed > 1.5 || index < 0 || !decision.usable || returns != [index] {
            if elapsed > 1.5 {
                st_reset(&lock)
            } else {
                lock = saved
            }
            if index >= 0 {
                index = -1
                decision = STDecision()
                decision.reason = returns.count > 1 ? ST_AMBIGUOUS : ST_GEOMETRY_REJECTED
            }
        }
        let locked = lock.matchedJoints != 0
        if !locked { tappedPushUp = false }
        if !held && locked {
            generation &+= 1
            exerciseAcquisition = ExerciseAcquisition()
            sawCrowd = false
        } else if held && !locked && frames.count > 1 {
            sawCrowd = true
        }
        let state: TrackingResult.State
        if index >= 0 { state = held ? .tracking : .acquired }
        else if locked { state = .withheld }
        else { state = held ? .lost : .searching }
        var output = lock.previous
        var rejected: Joint?
        if acquisitionExercise == .pushUp, index >= 0, decision.usable, !decision.swapped {
            if !held { shoulders = ShoulderHistory() }
            rejected = shoulders.check(Frame(raw: output), in: interior, at: now)
            if let rejected { output.present &= ~(1 << rejected.rawValue) }
        } else {
            shoulders = ShoulderHistory()
        }
        return TrackingResult(state: state, reason: TrackingReason(decision.reason),
                              lockID: locked ? generation : nil, detectionIndex: index >= 0 ? (seedIndex ?? index) : nil,
                              pose: index >= 0 ? Frame(raw: output) : nil,
                              usable: decision.usable, complete: decision.complete && rejected == nil, swapped: decision.swapped,
                              suspectBends: decision.suspectBends == 0 ? [] : Set(Joint.allCases.filter {
                                  decision.suspectBends & (1 << $0.rawValue) != 0
                              }), rejectedShoulder: rejected)
    }

    /// Start a new lock at a tap in normalized detector coordinates.
    /// Tap a visible torso. An ambiguous hit leaves the existing lock intact.
    public mutating func pickSubject(x: Double, y: Double, in frames: [Frame],
                                     requiring landmarks: [Landmark], crop: Region,
                                     interior: Region, at now: Double) -> TrackingResult? {
        guard now.isFinite, interior.contains(Sample(x: x, y: y, confidence: 1)) else { return nil }
        let candidates = Self.tapCandidates(x, y, frames, interior)
        guard let (index, distance) = candidates.first,
              candidates.count == 1 || candidates[1].1 - distance >= 0.15 else { return nil }
        return seed(index, in: frames, requiring: landmarks, crop: crop, interior: interior, at: now)
    }

    fileprivate static func tapCandidates(_ x: Double, _ y: Double, _ frames: [Frame],
                                          _ interior: Region) -> [(Int, Double)] {
        frames.enumerated().compactMap { i, frame -> (Int, Double)? in
            let aspect = frame.width / frame.height
            var distances: [Double] = []
            for (shoulder, hip, radius) in frame.tapSegments(in: interior) {
                let dx = (hip.x - shoulder.x) * aspect, dy = hip.y - shoulder.y
                let squared = dx * dx + dy * dy
                let tx = (x - shoulder.x) * aspect, ty = y - shoulder.y
                let along = min(1, max(0, (tx * dx + ty * dy) / squared))
                let distance = hypot(tx - along * dx, ty - along * dy) / squared.squareRoot()
                if distance <= radius { distances.append(distance) }
            }
            return distances.min().map { (i, $0) }
        }.sorted { $0.1 < $1.1 }
    }

    fileprivate mutating func seed(_ index: Int, in frames: [Frame], requiring landmarks: [Landmark],
                                   crop: Region, interior: Region, at now: Double) -> TrackingResult? {
        var selection = self
        selection.reset()
        selection.tappedPushUp = acquisitionExercise == .pushUp
        let result = selection.track([frames[index]], requiring: landmarks, crop: crop, interior: interior, at: now)
        guard result.usable, result.detectionIndex == 0 else { return nil }
        self = selection
        return TrackingResult(state: result.state, reason: result.reason, lockID: result.lockID,
                              detectionIndex: index, pose: result.pose, usable: result.usable,
                              complete: result.complete, swapped: result.swapped, suspectBends: result.suspectBends)
    }

    // A confirmed tap on the already tracked athlete should preserve the
    // measured motion history. A different or ambiguous track starts fresh.
    fileprivate mutating func confirmTap(_ index: Int, in frames: [Frame], requiring landmarks: [Landmark],
                                        crop: Region, interior: Region, at now: Double) -> TrackingResult? {
        var fresh = self
        guard let seeded = fresh.seed(index, in: frames, requiring: landmarks, crop: crop,
                                      interior: interior, at: now) else { return nil }
        if acquisitionExercise == .pushUp, lock.matchedJoints != 0, lock.hasUsableTime,
           now > lock.lastUsableAt, now - lock.lastUsableAt <= 0.08 {
            var preview = self
            let current = preview.track(frames, requiring: landmarks, crop: crop, interior: interior, at: now)
            if current.state == .tracking, current.usable, current.detectionIndex == index {
                preview.tappedPushUp = true
                self = preview
                return current
            }
        }
        self = fresh
        return seeded
    }

    public mutating func reset() {
        tappedPushUp = false
        shoulders = ShoulderHistory()
        st_reset(&lock)
        exerciseAcquisition = ExerciseAcquisition()
        sawCrowd = false
    }
}

/// One user gesture. Feed consecutive frames until accepted or finished.
/// A weak hip can locate a tap but cannot override the core acquisition gate.
public struct SubjectTap: Sendable {
    private let x: Double
    private let y: Double
    private var firstTime: Double?
    private var lastTime: Double?
    private var anchor: Anchor?
    public private(set) var finished = false

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    private struct Anchor: Sendable {
        let shoulder: Sample
        let hip: Sample
        let width: Double
        let height: Double

        func agrees(with other: Anchor) -> Bool {
            guard width == other.width, height == other.height else { return false }
            func distance(_ a: Sample, _ b: Sample) -> Double {
                hypot((a.x - b.x) * width / height, a.y - b.y)
            }
            let limit = 0.22 * distance(shoulder, hip)
            return distance(shoulder, other.shoulder) <= limit && distance(hip, other.hip) <= limit
        }
    }

    public mutating func update(_ tracker: inout SubjectTracker, in frames: [Frame],
                                requiring landmarks: [Landmark], crop: Region,
                                interior: Region, at now: Double) -> TrackingResult? {
        guard !finished else { return nil }
        finished = true
        guard now.isFinite, interior.contains(Sample(x: x, y: y, confidence: 1)),
              lastTime.map({ now > $0 }) ?? true,
              firstTime.map({ now - $0 <= 0.15 }) ?? true else { return nil }
        lastTime = now
        if firstTime == nil { firstTime = now }

        // Include weak rivals when checking for overlap. Never use detector
        // order as identity, and never follow a new person after a miss.
        var hits: [(Int, Anchor)] = []
        var compressed = false
        for (index, frame) in frames.enumerated() {
            guard frame.width > 0, frame.height > 0, frame.width.isFinite, frame.height.isFinite else { continue }
            let aspect = frame.width / frame.height
            var best: (Double, Anchor)?
            for (a, b) in [(Joint.leftShoulder, Joint.leftHip), (.rightShoulder, .rightHip)] {
                guard let shoulder = frame[a], let hip = frame[b],
                      shoulder.confidence >= 0.30, hip.confidence >= 0.20,
                      max(shoulder.confidence, hip.confidence) >= 0.40,
                      interior.contains(shoulder),
                      interior.contains(Sample(x: hip.x, y: hip.y, confidence: 1)) else { continue }
                let length = hypot((shoulder.x - hip.x) * aspect, shoulder.y - hip.y)
                if length < 0.045 {
                    // A foreshortened torso can expand on the next frame.
                    // It may defer a tap once but can never seed the lock.
                    if min(shoulder.confidence, hip.confidence) >= 0.5,
                       hypot((x - (shoulder.x + hip.x) / 2) * aspect, y - (shoulder.y + hip.y) / 2) < 0.03 {
                        compressed = true
                    }
                    continue
                }
                let distance = hypot((x - (shoulder.x + hip.x) / 2) * aspect,
                                     y - (shoulder.y + hip.y) / 2) / length
                if distance <= 0.25 && distance < (best?.0 ?? .infinity) {
                    best = (distance, Anchor(shoulder: shoulder, hip: hip, width: frame.width, height: frame.height))
                }
            }
            if let best { hits.append((index, best.1)) }
        }
        guard hits.count <= 1 else { return nil }
        let strict = SubjectTracker.tapCandidates(x, y, frames, interior)
        if let (index, distance) = strict.first {
            guard strict.count == 1 || strict[1].1 - distance >= 0.15,
                  hits.isEmpty || hits.first?.0 == index else { return nil }
            if anchor == nil, firstTime == now, let result = tracker.confirmTap(index, in: frames, requiring: landmarks,
                                                        crop: crop, interior: interior, at: now) { return result }
        }
        guard let (index, current) = hits.first else {
            // A crowd can hide the tapped subject for two capture ticks.
            // Wait only in empty space. A nearby weak torso or an earlier
            // candidate vetoes this path. Require two aligned hits afterwards.
            if tracker.acquisitionExercise == .pushUp, anchor == nil,
               let firstTime, now - firstTime <= 0.05, frames.count > 1,
               strict.isEmpty, !compressed, frames.allSatisfy({ frame in
                   guard frame.width > 0, frame.height > 0 else { return false }
                   let aspect = frame.width / frame.height
                   return [(Joint.leftShoulder, Joint.leftHip), (.rightShoulder, .rightHip)].allSatisfy { a, b in
                       guard let s = frame[a], let h = frame[b] else { return false }
                       let span = hypot((s.x - h.x) * aspect, s.y - h.y)
                       return hypot((x - (s.x + h.x) / 2) * aspect, y - (s.y + h.y) / 2) > max(0.06, span * 0.6)
                   }
               }) {
                finished = false
                return nil
            }
            // Wait through one empty initial detection. A later candidate
            // must still repeat before it can seed a lock.
            if anchor == nil, firstTime == now,
               frames.isEmpty || (tracker.acquisitionExercise == .pushUp && frames.count == 1 && compressed) { finished = false }
            return nil
        }
        if let anchor {
            guard anchor.agrees(with: current) else { return nil }
            guard max(anchor.shoulder.confidence, current.shoulder.confidence) >= 0.45 else {
                finished = false
                return nil
            }
            if let result = tracker.confirmTap(index, in: frames, requiring: landmarks,
                                         crop: crop, interior: interior, at: now) { return result }
        } else {
            anchor = current
        }
        finished = false
        return nil
    }
}
