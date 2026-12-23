import Foundation

/// Causal motion evidence for the short period before a subject is locked.
struct ExerciseAcquisition: Sendable {
    private typealias Point = SIMD2<Double>

    private struct Candidate: Sendable {
        let index: Int
        let center: Point
        let scale: Double
        let flexion: [Double?]
        let pushUpStance: Bool
        var history: [Motion] = []
        var stanceTimes: [Double] = []

        var range: Double {
            (0..<2).map { side -> Double in
                let observations = history.compactMap { entry -> (time: Double, angle: Double)? in
                    entry.angles[side].map { (entry.time, $0) }
                }
                guard observations.count >= 4, let first = observations.first, let last = observations.last,
                      last.time - first.time >= 0.12 else { return 0 }
                let angles = observations.map(\.angle)
                return (angles.max() ?? 0) - (angles.min() ?? 0)
            }.max() ?? 0
        }
    }

    private struct Motion: Sendable {
        let time: Double
        let angles: [Double?]
    }

    private var previous: [Candidate] = []
    private var lastTime: Double?

    // A solo upright observer can appear before the athlete or during
    // a detector miss. Wait for exercise evidence before auto acquisition.
    static func uprightObserver(_ frame: Frame, inside region: Region) -> Bool {
        guard frame.width > 0, frame.height > 0 else { return false }
        var visibleHands = 0
        for side in [[Joint.leftShoulder, .leftHip, .leftWrist],
                     [.rightShoulder, .rightHip, .rightWrist]] {
            guard let a = frame[side[0]], let b = frame[side[1]],
                  region.contains(a), region.contains(b) else { return false }
            let span = b.y - a.y
            guard span > 0.06, abs(a.x - b.x) * frame.width / frame.height < 0.60 * span else { return false }
            if let hand = frame[side[2]], region.contains(hand) {
                guard hand.y < b.y + 0.15 * span else { return false }
                visibleHands += 1
            }
        }
        return visibleHands > 0
    }

    // A frontal projection with both knees below the hips can also be a
    // transient detection at a cut. Confirm the stance before locking.
    static func needsStanceConfirmation(_ frame: Frame, inside region: Region) -> Bool {
        for side in [[Joint.leftShoulder, .leftHip, .leftKnee, .leftWrist],
                     [.rightShoulder, .rightHip, .rightKnee, .rightWrist]] {
            guard let a = frame[side[0]], let b = frame[side[1]],
                  let knee = frame[side[2]], let hand = frame[side[3]],
                  [a, b, knee, hand].allSatisfy({ region.contains($0) }),
                  b.y > a.y + 0.06, knee.y > b.y, hand.y > knee.y else { return false }
        }
        return true
    }

    mutating func choose(_ frames: [Frame], exercise: PoseQualityAnalyzer.Exercise,
                         inside region: Region, at time: Double) -> Int? {
        if let lastTime, time <= lastTime || time - lastTime > 0.18 { previous = [] }
        lastTime = time
        var candidates = frames.enumerated().compactMap {
            candidate($0.element, index: $0.offset, exercise: exercise, inside: region)
        }
        // Match only mutually unique nearby torsos. A collision starts
        // fresh evidence for the affected candidates.
        let neighbors = candidates.map { current in
            previous.indices.filter { j in
                let prior = previous[j]
                return hypot(current.center.x - prior.center.x, current.center.y - prior.center.y)
                    <= 0.35 * prior.scale && abs(log(current.scale / prior.scale)) < 0.4
            }
        }
        let claims = neighbors.flatMap { $0 }.reduce(into: [Int: Int]()) { $0[$1, default: 0] += 1 }
        for i in candidates.indices {
            if neighbors[i].count == 1, let j = neighbors[i].first, claims[j] == 1 {
                candidates[i].history = previous[j].history.filter { time - $0.time <= 0.8 }
                if candidates[i].pushUpStance {
                    candidates[i].stanceTimes = previous[j].stanceTimes.filter { time - $0 <= 0.4 }
                }
            }
            candidates[i].history.append(Motion(time: time, angles: candidates[i].flexion))
            if candidates[i].pushUpStance { candidates[i].stanceTimes.append(time) }
        }
        previous = candidates
        let inPosition = candidates.filter(\.pushUpStance)
        if exercise == .pushUp, inPosition.count == 1, let athlete = inPosition.first,
           athlete.stanceTimes.count >= 4, let first = athlete.stanceTimes.first, time - first >= 0.10 {
            return athlete.index
        }
        // A coaching bystander can move their arms while the athlete
        // is briefly absent. Require push-up geometry before ranking.
        if exercise == .pushUp && inPosition.isEmpty { return nil }
        let eligible = exercise == .pushUp ? inPosition : candidates
        let ranked = eligible.filter { $0.range > 0 }.sorted { $0.range > $1.range }
        guard let first = ranked.first, first.range >= 0.50,
              first.range - (ranked.dropFirst().first?.range ?? 0) >= 0.25 else { return nil }
        if exercise == .pushUp, inPosition.count > 1 {
            let winner = frames[first.index]
            guard [Joint.leftKnee, .rightKnee].contains(where: {
                guard let knee = winner[$0] else { return false }
                return knee.confidence >= 0.38 && region.contains(knee)
            }) else { return nil }
        }
        return first.index
    }

    private func candidate(_ frame: Frame, index: Int, exercise: PoseQualityAnalyzer.Exercise,
                           inside region: Region) -> Candidate? {
        guard frame.width.isFinite, frame.height.isFinite, frame.width > 0, frame.height > 0 else { return nil }
        let aspect = frame.width / frame.height
        func point(_ joint: Joint) -> Point? {
            guard let sample = frame[joint], sample.confidence >= (exercise == .pushUp ? 0.38 : 0.45), region.contains(sample) else { return nil }
            return Point(sample.x * aspect, sample.y)
        }
        var centers = [Point]()
        var scales = [Double]()
        var angles: [Double?] = [nil, nil]
        var stance = false
        for offset in [0, 6] {
            func read(_ local: Int) -> Point? {
                Joint(rawValue: UInt32(offset + local)).flatMap(point)
            }
            guard let shoulder = read(0), let hip = read(3) else { continue }
            let torso = shoulder - hip
            let scale = hypot(torso.x, torso.y)
            guard scale >= 0.045 else { continue }
            centers.append((shoulder + hip) / 2)
            scales.append(scale)
            if exercise == .pushUp {
                // Kneeling helpers can have both hands on the floor.
                // Their thighs point down and shins lie along the floor.
                if let knee = read(4), let ankle = read(5),
                   knee.y - hip.y > 0.65 * scale, abs(knee.x - hip.x) < 0.4 * scale,
                   abs(ankle.y - knee.y) < 0.3 * scale, abs(ankle.x - knee.x) > 0.5 * scale {
                    continue
                }
                if let wrist = read(2), let knee = read(4),
                   wrist.y > max(shoulder.y, hip.y) + 0.30 * scale,
                   wrist.y >= knee.y - 0.15 * scale, knee.y <= hip.y + 0.6 * scale {
                    stance = true
                }
                guard abs(torso.x) >= 0.75 * abs(torso.y) else { continue }
                if let wrist = read(2), let elbow = read(1),
                   wrist.y > max(shoulder.y, hip.y) + 0.22 * scale,
                   elbow.y >= shoulder.y - 0.12 * scale,
                   abs(wrist.x - shoulder.x) <= 0.7 * scale {
                    stance = true
                }
                if let knee = read(4) {
                    let thigh = hip - knee
                    let dot = torso.x * thigh.x + torso.y * thigh.y
                    let cross = torso.x * thigh.y - torso.y * thigh.x
                    // Shoulder, hip and knee travel in the same general
                    // direction. Reject standing and folded silhouettes.
                    if dot > 0.12 * scale * scale && abs(cross) <= dot {
                        stance = true
                    }
                }
            }
            let chain = exercise == .squat ? [3, 4, 5] : [0, 1, 2]
            guard let a = read(chain[0]), let b = read(chain[1]), let c = read(chain[2]) else { continue }
            let u = a - b, v = c - b
            let lu = hypot(u.x, u.y), lv = hypot(v.x, v.y)
            guard min(lu, lv) >= 0.15 * scale else { continue }
            let cosine = (u.x * v.x + u.y * v.y) / (lu * lv)
            angles[offset / 6] = acos(min(1, max(-1, cosine)))
        }
        guard !centers.isEmpty else { return nil }
        let count = Double(centers.count)
        return Candidate(index: index, center: centers.reduce(.zero, +) / count,
                         scale: scales.reduce(0, +) / count,
                         // The more flexed arm represents alternating curls.
                         flexion: exercise == .bicepCurl ? [angles.compactMap { $0 }.min(), nil] : angles,
                         pushUpStance: stance)
    }
}
