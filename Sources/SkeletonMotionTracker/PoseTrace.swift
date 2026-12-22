#if canImport(CoreML) && canImport(CoreImage) && canImport(Vision)
import Foundation

/// One serial detection only. IDs index measurements within this frame.
/// Boxes and points use top-left image pixels. Crop maps the 288x384 model input.
@_spi(Diagnostics) public final class PoseTrace: Encodable {
    struct Point: Encodable {
        let x, y: Double
        let confidence: Float
    }
    typealias Points = [String: Point]
    static func points(_ frame: Frame) -> Points {
        var result = Points()
        for joint in Joint.allCases {
            if let p = frame[joint] {
                result[String(describing: joint)] = Point(x: p.x * frame.width, y: p.y * frame.height,
                                                        confidence: p.confidence)
            }
        }
        return result
    }

    struct Measurement: Encodable {
        let source: String
        let box, crop: CGRect
        let sourceTime: Double
        let points: Points
        let score: Float?
        var decision: String
    }
    final class Fusion: Encodable {
        let primary: Int
        var aligned = [Int]()
        var reason = "noConsensus"
        var joints = [String: String]()
        var output = Points()
        init(_ id: Int) { primary = id }
    }

    let run, clip: String
    let frame: Int
    let timestamp: Double
    let model = "RTMPose-X"
    var size = CGSize.zero
    var measurements = [Measurement]()
    var alternatives = [Int]()
    var outputs = [Fusion]()

    public init(run: String, clip: String, frame: Int, timestamp: Double) {
        self.run = run
        self.clip = clip
        self.frame = frame
        self.timestamp = timestamp
    }

    func record(_ pose: Frame, source: String, box: CGRect, crop: CGRect, time: Double,
                score: Float?, decision: String) -> Int {
        measurements.append(Measurement(source: source, box: box, crop: crop, sourceTime: time,
                                        points: Self.points(pose), score: score,
                                        decision: score == nil ? "bodyScoreOrShoulder" : decision))
        return measurements.count - 1
    }
    func output(_ id: Int) -> Fusion {
        measurements[id].decision = "primary"
        let fusion = Fusion(id)
        outputs.append(fusion)
        return fusion
    }
}
#endif
