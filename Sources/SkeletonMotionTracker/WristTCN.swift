import Foundation
#if canImport(CoreML)
import CoreML
#endif

/// Share the immutable weights across streams. Each analyzer owns its own
/// history. Load off the capture thread before starting a session.
public final class WristTCN: @unchecked Sendable {
    public enum LoadError: Error { case unsupported, missingResource }
    #if canImport(CoreML)
    private let model: MLModel
    private let mutex = NSLock()
    #endif

    public init(exercise: PoseQualityAnalyzer.Exercise? = nil) throws {
        #if canImport(CoreML)
        let name = exercise == .pushUp ? "PushUpTCN" : "WristTCN"
        guard let source = Bundle.module.url(forResource: name, withExtension: "mlmodel", subdirectory: "Models") else {
            throw LoadError.missingResource
        }
        let compiled = try MLModel.compileModel(at: source)
        defer { try? FileManager.default.removeItem(at: compiled) }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        model = try MLModel(contentsOf: compiled, configuration: configuration)
        #else
        throw LoadError.unsupported
        #endif
    }

    fileprivate func predict(_ features: [Float]) throws -> SIMD2<Double>? {
        #if canImport(CoreML)
        mutex.lock()
        defer { mutex.unlock() }
        let input = try MLMultiArray(shape: [36, 1, 17], dataType: .float32)
        for i in features.indices { input[i] = NSNumber(value: features[i]) }
        let values = try MLDictionaryFeatureProvider(dictionary: ["history": MLFeatureValue(multiArray: input)])
        guard let output = try model.prediction(from: values).featureValue(for: "residual")?.multiArrayValue,
              output.count == 2 else { return nil }
        let v = SIMD2(output[0].doubleValue, output[1].doubleValue)
        return v.x.isFinite && v.y.isFinite ? v : nil
        #else
        return nil
        #endif
    }
}

struct SkeletonWindow: Sendable {
    typealias Point = SIMD2<Double>
    private var frames: [[Joint: Sample]] = []
    private var last: Double?

    mutating func append(_ samples: [Joint: Sample], at time: Double) {
        if let last, abs(time - last - 1.0 / 30) > 0.008 { frames.removeAll() }
        last = time
        if frames.count == 17 { frames.removeFirst() }
        frames.append(samples)
    }

    // A sliding hand should follow the motion even if it is close to the floor.
    private func sliding(_ observations: [Sample], aspect: Double, length: Double) -> Bool {
        guard observations.count >= 3 else { return false }
        let end = observations.count - 1
        let a = observations[end - 2], b = observations[end - 1], c = observations[end]
        let dx = (c.x - b.x) * aspect, dy = c.y - b.y
        let speed = hypot(dx, dy)
        let previous = hypot((b.x - a.x) * aspect, b.y - a.y)
        return abs(dx) > abs(dy) && speed > 0.05 * length && previous > 0.02 * length &&
            dx * (b.x - a.x) * aspect + dy * (b.y - a.y) > 0.7 * speed * previous
    }

    // Use recent measured samples only for support on the floor.
    func contact(_ wrist: Joint, aspect: Double) -> SIMD2<Double>? {
        guard wrist == .leftWrist || wrist == .rightWrist, frames.count >= 5 else { return nil }
        let shoulder: Joint = wrist == .leftWrist ? .leftShoulder : .rightShoulder
        let hip: Joint = wrist == .leftWrist ? .leftHip : .rightHip
        guard let recent = frames.dropLast().suffix(2).last(where: { $0[wrist] != nil }),
              let hand = recent[wrist], let a = recent[shoulder], let b = recent[hip],
              min(a.confidence, b.confidence) >= 0.35 else { return nil }
        let length = hypot((a.x - b.x) * aspect, a.y - b.y)
        guard length >= 0.05, hand.y > a.y + 0.10 * length,
              hand.y > b.y, abs(a.x - b.x) * aspect > 0.40 * length else { return nil }
        let observations = frames.dropLast().suffix(9).compactMap { $0[wrist] }
        // Extrapolate one step at most, even on the second hidden tick.
        // Never form velocity from observations separated by a dropout.
        let gap = frames[frames.count - 2][wrist] == nil ? 2 : 1
        if sliding(observations, aspect: aspect, length: length) {
            guard frames.dropLast(gap).suffix(3).allSatisfy({ $0[wrist] != nil }) else { return nil }
            guard let previous = observations.dropLast().last,
                  min(hand.confidence, previous.confidence) >= 0.7 else { return nil }
            let delta = SIMD2(hand.x - previous.x, hand.y - previous.y)
            let speed = hypot(delta.x * aspect, delta.y)
            guard speed > 0, speed <= 0.12 * length else { return nil }
            return SIMD2(hand.x, hand.y) + delta
        }
        // A slow slide can stay below the two-step speed threshold.
        // Require consistent horizontal movement over three full intervals.
        let path = frames.dropLast(gap).suffix(4).compactMap { $0[wrist] }
        if path.count == 4, path.allSatisfy({ $0.confidence >= 0.7 }) {
            let dx = hand.x - path[0].x
            let travel = abs(dx) * aspect
            if travel > 0.05 * length, travel < 0.24 * length,
               abs(hand.y - path[0].y) < 0.6 * travel,
               zip(path, path.dropFirst()).allSatisfy({ ($1.x - $0.x) * dx > 0 }) {
                return SIMD2(hand.x + dx / 3, hand.y)
            }
        }
        let samples = observations.filter {
            $0.confidence >= 0.4 && hypot(($0.x - hand.x) * aspect, $0.y - hand.y) < 0.12 * length
        }
        guard samples.count >= 4 else { return nil }
        let xs = samples.map(\.x).sorted(), ys = samples.map(\.y).sorted()
        let median = SIMD2(xs[xs.count / 2], ys[ys.count / 2])
        // A newly selected hand has little history. During elbow flexion
        // the detector can pull the wrist up from the floor. Use the lower
        // edge only for a compact, continuous cluster, after both slide checks.
        if observations.count <= 6, samples.count == observations.count,
           frames.dropLast(gap).suffix(observations.count).allSatisfy({ $0[wrist] != nil }),
           (xs.last! - xs[0]) * aspect < 0.10 * length,
           ys.last! - ys[0] < 0.12 * length {
            return SIMD2(median.x, min(ys.last!, median.y + 0.06 * length))
        }
        let localSamples = samples.suffix(3)
        // Hand slides mostly follow the floor. Vertical jitter increases
        // when the elbow folds, so use the longer history for height.
        let localX = localSamples.map(\.x).sorted()[1]
        // With a short projected torso a single pixel can move the median.
        // Average only tight, confident clusters in a front view.
        let heights = localSamples.map(\.y).sorted()
        let opposite: Joint = wrist == .leftWrist ? .rightShoulder : .leftShoulder
        let frontal = recent[opposite].map { $0.confidence >= 0.7 && abs($0.x - a.x) * aspect > length } ?? false
        let compact = heights[2] - heights[0] < 0.06 * length
        let localY = frontal && compact && localSamples.allSatisfy({ $0.confidence >= 0.7 })
            ? heights.reduce(0, +) / 3 : heights[1]
        let stableHeight = abs(localY - median.y) < 0.04 * length
        let driftX = abs(localX - median.x) * aspect > 0.01 * length
        return SIMD2(driftX ? 0.5 * (median.x + localX) : median.x,
                     stableHeight ? 0.5 * (median.y + localY) : median.y)
    }

    // Support poses can keep the hand planted while the elbow moves.
    // Check actual wrist stability even when the elbow disappears and
    // inference falls back to the geometric estimate.
    func planted(_ wrist: Joint, aspect: Double, pushUp: Bool = false) -> Bool {
        guard wrist == .leftWrist || wrist == .rightWrist, frames.count >= 6 else { return false }
        let last = frames.count - 2
        let base = frames[last][wrist] == nil ? last - 1 : last
        let left = wrist == .leftWrist
        guard let hand = frames[base][wrist],
              let shoulder = frames[base][left ? .leftShoulder : .rightShoulder],
              let hip = frames[base][left ? .leftHip : .rightHip],
              min(shoulder.confidence, hip.confidence, hand.confidence) >= 0.7 else { return false }
        let span = abs(shoulder.x - hip.x) * aspect
        guard span > max(0.05, abs(shoulder.y - hip.y)), hand.y > shoulder.y else { return false }
        if pushUp, sliding(frames[(base-2)...base].compactMap { $0[wrist] },
                                    aspect: aspect, length: span) { return false }
        return (base-3..<base).allSatisfy { i in
            guard let p = frames[i][wrist], p.confidence >= 0.7 else { return false }
            return hypot((p.x - hand.x) * aspect, p.y - hand.y) < (pushUp ? 0.24 : 0.15) * span
        }
    }

    func movement(for wrist: Joint, aspect: Double, model: WristTCN) -> Point? {
        guard wrist == .leftWrist || wrist == .rightWrist, frames.count >= 16 else { return nil }
        let side = wrist == .leftWrist ? 0 : 6
        func point(_ i: Int, _ j: Int) -> Point? {
            guard let joint = Joint(rawValue: UInt32((j + side) % 12)),
                  let p = frames[i][joint], p.confidence >= 0.7 else { return nil }
            return Point(p.x * aspect, p.y)
        }
        let now = frames.count - 1
        let base = point(now - 1, 2) == nil ? now - 2 : now - 1
        guard base >= 1, point(base, 2) != nil, point(base - 1, 2) != nil,
              let shoulder = point(base, 0), let hip = point(base, 3),
              let elbow = point(base, 1), let current = point(now, 1) else { return nil }
        let scale = hypot(shoulder.x - hip.x, shoulder.y - hip.y)
        guard scale >= 0.05 else { return nil }

        // [joint x (dx,dy,valid), 1, time]. Zero mask for left padding,
        // missing points and hidden wrists. Never feed back predictions.
        var input = [Float](repeating: 0, count: 36 * 17)
        for j in 0..<12 {
            guard let origin = point(base, j) else { continue }
            for i in frames.indices {
                guard let p = point(i, j) else { continue }
                let index = 51 * j + 16 - now + i
                let delta = (p - origin) / scale
                input[index] = Float(min(1, max(-1, delta.x)))
                input[index + 17] = Float(min(1, max(-1, delta.y)))
                input[index + 34] = 1
            }
        }
        guard let residual = try? model.predict(input) else { return nil }
        let delta = current - elbow + residual * scale
        return Point(delta.x / aspect, delta.y)
    }
}
