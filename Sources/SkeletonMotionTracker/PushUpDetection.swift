import Foundation

/// Select a single observation per torso across upright and quarter-turn passes.
/// All inputs must already be mapped back to the same detector coordinates.
public enum PushUpDetection {
    private struct Body {
        let frame: Frame
        let shoulder, hip: SIMD2<Double>
        let size, quality: Double

        init?(_ frame: Frame) {
            guard frame.width > 0, frame.height > 0 else { return nil }
            let aspect = frame.width / frame.height
            func center(_ a: Joint, _ b: Joint) -> SIMD2<Double>? {
                let pts = [a,b].compactMap { frame[$0] }.filter { $0.confidence >= 0.2 }
                guard !pts.isEmpty else { return nil }
                return pts.reduce(SIMD2<Double>.zero) { $0 + SIMD2($1.x * aspect, $1.y) } / Double(pts.count)
            }
            guard let s = center(.leftShoulder, .rightShoulder), let h = center(.leftHip, .rightHip) else { return nil }
            let span = hypot(s.x - h.x, s.y - h.y)
            guard span >= 0.045 else { return nil }
            self.frame = frame
            shoulder = s
            hip = h
            size = span
            var best = 0.0
            for side in [[Joint.leftShoulder, .leftHip, .leftWrist, .leftKnee],
                         [.rightShoulder, .rightHip, .rightWrist, .rightKnee]] {
                guard let a = frame[side[0]], let b = frame[side[1]] else { continue }
                var score = Double(min(a.confidence, b.confidence))
                if let wrist = frame[side[2]], wrist.y > a.y + 0.12 * span {
                    score += 0.55 * Double(wrist.confidence)
                }
                score += 0.15 * Double(frame[side[3]]?.confidence ?? 0)
                best = max(best, score)
            }
            quality = best
        }

        // A split observation can contain the same arm without hips.
        // Replace it only with a unique matching complete observation.
        func containsArm(of fragment: Frame) -> Bool {
            guard frame.width == fragment.width, frame.height == fragment.height else { return false }
            for side in [[Joint.leftShoulder, .leftElbow, .leftWrist],
                         [.rightShoulder, .rightElbow, .rightWrist]] {
                if side.allSatisfy({ key in
                    guard let a = fragment[key], let b = frame[key],
                          min(a.confidence, b.confidence) >= 0.4 else { return false }
                    return hypot((a.x - b.x) * frame.width / frame.height, a.y - b.y) < 0.20 * size
                }) { return true }
            }
            return false
        }

        func overlaps(_ other: Body) -> Bool {
            let a = shoulder - other.shoulder, b = hip - other.hip
            return max(hypot(a.x, a.y), hypot(b.x, b.y)) < 0.52 * max(size, other.size)
        }
    }

    public static func merge(_ primary: [Frame], alternatives: [[Frame]]) -> [Frame] {
        var result = primary
        for pass in alternatives {
            let existing = result.map(Body.init)
            let candidates = pass.compactMap(Body.init).filter {
                let axis = $0.shoulder - $0.hip
                return abs(axis.x) > 0.75 * abs(axis.y) && $0.quality >= 0.45
            }
            func matches(_ index: Int, _ body: Body) -> Bool {
                existing[index]?.overlaps(body) ?? body.containsArm(of: result[index])
            }
            for body in candidates {
                let hits = existing.indices.filter { matches($0, body) }
                if hits.isEmpty {
                    result.append(body.frame)
                } else if hits.count == 1, let index = hits.first,
                          candidates.filter({ matches(index, $0) }).count == 1,
                          body.quality > (existing[index]?.quality ?? 0) + 0.06 {
                    result[index] = body.frame
                }
            }
        }
        return result
    }
}

#if canImport(Vision) && canImport(CoreVideo)
import Vision
import CoreVideo
import ImageIO

@available(macOS 11, iOS 14, tvOS 14, *)
public extension PushUpDetection {
    /// Opt-in second views for a physically upright pixel buffer. Always
    /// resolve the additional observations before tracking or masking.
    static func redetect(_ primary: [Frame], buffer: CVPixelBuffer, timestamp: Double) throws -> [Frame] {
        let keys: [VNHumanBodyPoseObservation.JointName] = [
            .leftShoulder, .leftElbow, .leftWrist, .leftHip, .leftKnee, .leftAnkle,
            .rightShoulder, .rightElbow, .rightWrist, .rightHip, .rightKnee, .rightAnkle,
            .nose, .neck, .root, .leftEye, .rightEye, .leftEar, .rightEar
        ]
        var passes = [[Frame]]()
        for orientation in [CGImagePropertyOrientation.left, .right] {
            let request = VNDetectHumanBodyPoseRequest()
            try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: orientation, options: [:]).perform([request])
            let frames = try (request.results ?? []).map { observation -> Frame in
                let points = try observation.recognizedPoints(.all)
                var samples = [Joint: Sample]()
                for (i, key) in keys.enumerated() {
                    guard let p = points[key], p.confidence > 0, let joint = Joint(rawValue: UInt32(i)) else { continue }
                    let x = p.location.x, y = p.location.y
                    samples[joint] = orientation == .left
                        ? Sample(x: y, y: x, confidence: p.confidence)
                        : Sample(x: 1 - y, y: 1 - x, confidence: p.confidence)
                }
                return Frame(width: Double(CVPixelBufferGetWidth(buffer)), height: Double(CVPixelBufferGetHeight(buffer)),
                             timestamp: timestamp, samples: samples)
            }
            passes.append(frames)
        }
        return merge(primary, alternatives: passes)
    }
}
#endif
