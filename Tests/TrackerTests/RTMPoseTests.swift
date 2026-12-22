import XCTest
@_spi(Diagnostics) @testable import SkeletonMotionTracker

#if canImport(CoreML) && canImport(Vision)
import CoreML

@available(macOS 13, iOS 16, tvOS 16, *)
final class RTMPoseTests: XCTestCase {
    func testSimCCConvertsAnatomicalWristToImagePixels() throws {
        let crop = RTMPoseDetector.crop(CGRect(x: 40, y: 20, width: 120, height: 160))
        XCTAssertEqual(crop, CGRect(x: 25, y: 0, width: 150, height: 200))
        let x = try MLMultiArray(shape: [1, 17, 576], dataType: .float32)
        let y = try MLMultiArray(shape: [1, 17, 768], dataType: .float32)
        for array in [x, y] {
            for i in 0..<array.count { array[i] = 0 }
        }
        x[[0, 9, 288]] = 0.8
        y[[0, 9, 192]] = 0.6
        let size = CGSize(width: 400, height: 250)
        let pose = try RTMPoseDetector.decode(x: x, y: y, crop: crop, size: size, timestamp: 2)
        let hand = try XCTUnwrap(pose[.leftWrist])
        XCTAssertEqual(hand.x, 0.25, accuracy: 1e-6)
        XCTAssertEqual(hand.y, 0.2, accuracy: 1e-6)
        XCTAssertEqual(hand.confidence, 0.7, accuracy: 1e-6)
        XCTAssertNil(pose[.rightWrist])
        XCTAssertThrowsError(try RTMPoseDetector.decode(x: y, y: x, crop: crop, size: size, timestamp: 2))
        x[9 * 576] = NSNumber(value: Float.nan)
        XCTAssertThrowsError(try RTMPoseDetector.decode(x: x, y: y, crop: crop, size: size, timestamp: 2))
    }

    func testConsensusRequiresOneAlignedTorsoAndKeepsMeasurementConfidence() throws {
        func body(_ wrist: Double?, _ confidence: Float, time: Double = 1) -> Frame {
            var points: [Joint: Sample] = [
                .leftShoulder: .init(x: 0.3, y: 0.4, confidence: 1),
                .rightShoulder: .init(x: 0.4, y: 0.4, confidence: 1),
                .leftHip: .init(x: 0.6, y: 0.4, confidence: 1),
                .rightHip: .init(x: 0.7, y: 0.4, confidence: 1)]
            if let wrist { points[.leftWrist] = .init(x: wrist, y: 0.6, confidence: confidence) }
            return Frame(width: 640, height: 480, timestamp: time, samples: points)
        }
        let first = body(0.3, 0.7), second = body(0.34, 0.95)
        let combined = RTMPoseDetector.consensusPose(first, alternatives: [second])
        for candidates in [[second], [first], [first, second], [], [body(nil, 1)], [body(0.9, 1)]] {
            let audit = PoseTrace.Fusion(0)
            let traced = RTMPoseDetector.consensusPose(first, alternatives: candidates, audit: audit)
            let plain = RTMPoseDetector.consensusPose(first, alternatives: candidates)
            for joint in Joint.allCases {
                XCTAssertEqual(traced[joint]?.x, plain[joint]?.x)
                XCTAssertEqual(traced[joint]?.y, plain[joint]?.y)
                XCTAssertEqual(traced[joint]?.confidence, plain[joint]?.confidence)
            }
            if candidates.count == 1 {
                XCTAssertEqual(audit.aligned, [0])
                XCTAssertEqual(audit.joints["rightHip"], "confidence")
                let x = candidates[0][.leftWrist]?.x
                let expected = x == nil ? "missingAlternative" : x == 0.9 ? "distance" : x == 0.3 ? "confidence" : "average"
                XCTAssertEqual(audit.joints["leftWrist"], expected)
            } else {
                XCTAssertEqual(audit.reason, candidates.isEmpty ? "noAlignedTorso" : "ambiguous")
            }
        }
        let wrist = try XCTUnwrap(combined[.leftWrist])
        XCTAssertEqual(wrist.x, 0.32, accuracy: 1e-6)
        XCTAssertEqual(wrist.confidence, 0.7)
        for others in [[second, second], [body(0.6, 1)], [body(0.33, 0.5)], [body(0.33, 1, time: 0)]] {
            XCTAssertEqual(RTMPoseDetector.consensusPose(first, alternatives: others)[.leftWrist]?.x, 0.3)
        }
        XCTAssertNil(RTMPoseDetector.consensusPose(body(nil, 0), alternatives: [second])[.leftWrist])
    }

    func testNMSPreservesNeighborsAndRejectsWeakBoxes() {
        let first = CGRect(x: 0, y: 10, width: 50, height: 80)
        let second = first.offsetBy(dx: 40, dy: 0)
        let kept = RTMPoseDetector.suppress([(first.offsetBy(dx: 3, dy: 2), 0.6), (first, 0.9),
                                              (second, 0.8), (second.offsetBy(dx: 60, dy: 0), 0.25)])
        XCTAssertEqual(kept, [first, second])
    }
}
#endif
