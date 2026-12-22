import Foundation

/// Output-only check for a single shoulder separating from a stable torso.
/// Never choose a person or synthesize a joint from this history.
struct ShoulderHistory: Sendable {
    private typealias Point = SIMD2<Double>
    private struct Torso: Sendable {
        let left: Point, right: Point, leftHip: Point, rightHip: Point
        let scale: Double, time: Double, aspect: Double
    }
    private var previous: Torso?
    private var stable = false

    mutating func check(_ frame: Frame, in region: Region, at now: Double) -> Joint? {
        let aspect = frame.width / frame.height
        func point(_ joint: Joint) -> Point? {
            guard let p = frame[joint], p.confidence >= 0.45, region.contains(p) else { return nil }
            return Point(p.x * aspect, p.y)
        }
        func length(_ p: Point) -> Double { hypot(p.x, p.y) }
        guard let l = point(.leftShoulder), let r = point(.rightShoulder),
              let a = point(.leftHip), let b = point(.rightHip) else {
            self = Self()
            return nil
        }
        let scale = min(length(l - a), length(r - b))
        let current = Torso(left: l, right: r, leftHip: a, rightHip: b,
                            scale: scale, time: now, aspect: aspect)
        guard let p = previous, aspect == p.aspect, p.scale >= 0.08,
              now > p.time, now - p.time <= 0.15 else {
            previous = current
            stable = false
            return nil
        }
        // Compare hip-relative motion on each side. Coherent translations
        // and bilateral rapid push-ups should not look like isolated jumps.
        let dl = (l - p.left) - (a - p.leftHip)
        let dr = (r - p.right) - (b - p.rightHip)
        let hipsQuiet = max(length(a - p.leftHip), length(b - p.rightHip)) <= 0.20 * p.scale
        let divergence = length(dl - dr) / p.scale
        if stable, hipsQuiet, divergence > 0.45 {
            // Do not learn the outlier as the baseline for the next frame.
            if length(dl) > 0.40 * p.scale, length(dr) < 0.20 * p.scale { return .leftShoulder }
            if length(dr) > 0.40 * p.scale, length(dl) < 0.20 * p.scale { return .rightShoulder }
        }
        stable = hipsQuiet && divergence < 0.20 && now - p.time <= 0.08
        previous = current
        return nil
    }
}
