/// Optional two-dimensional One Euro filter for drawing one tracker stream.
/// Never feeds back into selection. Use TrackingResult.pose for measurements.
public struct DisplaySmoother: Sendable {
    private struct History: Sendable {
        let raw: Sample
        let drawn: Sample
        let vx: Double
        let vy: Double
    }

    private var history: [Joint: History] = [:]
    private var previousTime: Double?
    private var lockID: UInt64?
    private var width = 0.0
    private var height = 0.0

    public init() {}

    public mutating func reset() { self = Self() }

    /// Omit missing and out-of-crop joints. Never interpolate across lock changes or gaps.
    public mutating func update(_ result: TrackingResult, interior: Region) -> [Joint: Sample] {
        update(result, interior: interior, excluding: [])
    }

    mutating func update(_ result: TrackingResult, interior: Region,
                         excluding: Set<Joint>) -> [Joint: Sample] {
        guard let pose = result.pose, let id = result.lockID, pose.timestamp.isFinite else {
            reset()
            return [:]
        }
        let dt = pose.timestamp - (previousTime ?? pose.timestamp)
        if result.state == .acquired || id != lockID || dt <= 0 || dt > 0.15
            || width != pose.width || height != pose.height {
            history.removeAll(keepingCapacity: true)
        }
        previousTime = pose.timestamp
        lockID = id
        width = pose.width
        height = pose.height
        for joint in Joint.allCases {
            guard !excluding.contains(joint), let raw = pose[joint], interior.contains(raw) else {
                history[joint] = nil
                continue
            }
            guard let previous = history[joint], interior.contains(previous.drawn) else {
                history[joint] = History(raw: raw, drawn: raw, vx: 0, vy: 0)
                continue
            }

            // Filter velocity first. Speed in image heights/s avoids horizontal
            // bias on widescreen inputs. These are display defaults, not rule thresholds.
            let velocityGain = gain(hz: 1, dt: dt)
            let dx = (raw.x - previous.raw.x) * width / height / dt
            let dy = (raw.y - previous.raw.y) / dt
            let vx = previous.vx + velocityGain * (dx - previous.vx)
            let vy = previous.vy + velocityGain * (dy - previous.vy)
            let speed = (vx * vx + vy * vy).squareRoot()
            let alpha = gain(hz: 1.5 + 12 * speed, dt: dt)
            let drawn = Sample(x: previous.drawn.x + alpha * (raw.x - previous.drawn.x),
                               y: previous.drawn.y + alpha * (raw.y - previous.drawn.y),
                               confidence: raw.confidence)
            history[joint] = History(raw: raw, drawn: drawn, vx: vx, vy: vy)
        }
        return history.mapValues(\.drawn)
    }

    private func gain(hz: Double, dt: Double) -> Double {
        1 / (1 + 1 / (2 * .pi * hz * dt))
    }
}
