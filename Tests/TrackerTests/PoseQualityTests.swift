import SkeletonMotionTracker
import XCTest

final class PoseQualityTests: XCTestCase {
    private let full = Region(x: 0, y: 0, width: 1, height: 1)
    private var tracker = SubjectTracker()
    private var analyzer = PoseQualityAnalyzer(scoring: [.leftShoulder, .leftWrist])

    private func step(_ t: Double, _ wrist: Double?, confidence: Float = 0.9,
                      width: Double = 640) -> PoseQuality {
        var points: [Joint: Sample] = [
            .leftShoulder: Sample(x: 0.3, y: 0.2, confidence: 0.9),
            .leftHip: Sample(x: 0.3, y: 0.6, confidence: 0.9),
            .leftElbow: Sample(x: 0.3, y: 0.4, confidence: 0.9),
            .leftKnee: Sample(x: 0.3, y: 0.8, confidence: 0.9)
        ]
        if let wrist { points[.leftWrist] = Sample(x: wrist, y: 0.4, confidence: confidence) }
        let frame = Frame(width: width, height: 480, timestamp: t, samples: points)
        let result = tracker.track([frame], requiring: [.shoulder, .hip], crop: full, interior: full, at: t)
        XCTAssertEqual(result.pose?[.leftWrist]?.x, wrist)
        return analyzer.update(result, interior: full)
    }

    func testPredictionExpiresWithoutInflatingScore() {
        _ = step(0, 0.45)
        XCTAssertEqual(step(0.04, 0.46).score, 0.9, accuracy: 0.001)
        let missing = step(0.08, nil)
        XCTAssertEqual(missing.score, 0.45, accuracy: 0.001)
        XCTAssertEqual(missing.joints[.leftWrist]?.issues, [.missing])
        guard case let .predicted(x, _, age) = missing.display[.leftWrist] else {
            return XCTFail("Expected a display prediction")
        }
        XCTAssertEqual(x, 0.47, accuracy: 0.001)
        XCTAssertEqual(age, 0.04, accuracy: 0.001)
        XCTAssertNil(step(0.15, nil).display[.leftWrist])
        guard case let .smoothed(point) = step(0.18, 0.48).display[.leftWrist] else {
            return XCTFail("Expected fresh measurement")
        }
        XCTAssertEqual(point.x, 0.48)
    }

    func testMissingWristFollowsVisibleArmReversal() {
        for (i, x) in [0.30, 0.32, 0.30].enumerated() {
            let t = Double(i) / 30
            var points: [Joint: Sample] = [
                .leftShoulder: Sample(x: x, y: 0.2, confidence: 1),
                .leftElbow: Sample(x: x, y: 0.4, confidence: 1),
                .leftHip: Sample(x: x, y: 0.6, confidence: 1)]
            if i < 2 { points[.leftWrist] = Sample(x: x + 0.15, y: 0.4, confidence: 1) }
            let frame = Frame(width: 640, height: 480, timestamp: t, samples: points)
            let result = tracker.track([frame], requiring: [.shoulder, .hip], crop: full, interior: full, at: t)
            let quality = analyzer.update(result, interior: full)
            if i == 2 {
                guard case let .predicted(wrist, _, _) = quality.display[.leftWrist] else {
                    return XCTFail("Missing prediction")
                }
                XCTAssertEqual(wrist, 0.45, accuracy: 0.001)
                XCTAssertNil(result.pose?[.leftWrist])
                XCTAssertEqual(quality.joints[.leftWrist]?.score, 0)
            }
        }
    }

    func testPredictionRespectsCropDisplacementAndTime() {
        for (start, next, moment) in [(0.94, 0.98, 0.08), (0.45, 0.50, 0.12),
                                      (0.45, 0.46, 0.04), (0.45, 0.46, 0.03)] {
            tracker.reset()
            _ = step(0, start)
            _ = step(0.04, next)
            XCTAssertNil(step(moment, nil).display[.leftWrist])
        }
    }

    func testQualityDisplayReducesSyntheticJitter() throws {
        var total = 0.0
        for i in 0..<60 {
            let x = i.isMultiple(of: 2) ? 0.44 : 0.46
            let quality = step(Double(i) / 30, x)
            guard case let .smoothed(point) = quality.display[.leftWrist] else {
                return XCTFail("Jitter should stay measurable")
            }
            if i >= 10 { total += abs(point.x - 0.45) }
        }
        XCTAssertLessThan(total / 50, 0.005)
    }

    func testSpeedAndJumpDoNotTrainOrPredict() {
        _ = step(0, 0.45)
        _ = step(0.03, 0.45)
        let fast = step(0.05, 0.55)
        XCTAssertEqual(fast.joints[.leftWrist]?.issues, [.excessiveSpeed])
        XCTAssertNil(fast.display[.leftWrist])
        XCTAssertNil(step(0.06, nil).display[.leftWrist])
        let jump = step(0.09, 0.90)
        XCTAssertEqual(jump.joints[.leftWrist]?.issues, [.jump, .excessiveSpeed])
        XCTAssertEqual(jump.joints[.leftWrist]?.score, 0)
        XCTAssertNotNil(step(0.12, 0.45).display[.leftWrist])
    }

    func testCalibrationUsesPixelAspectAndResetsForNewPerson() throws {
        for i in 0..<9 { _ = step(Double(i) * 0.04, 0.45) }
        let abnormal = step(0.42, 0.60)
        XCTAssertEqual(try XCTUnwrap(abnormal.proportions[.leftWrist]), 0.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(abnormal.proportions[.leftKnee]), 0.5, accuracy: 0.001)
        XCTAssertEqual(abnormal.joints[.leftWrist]?.issues, [.unusualProportion])
        XCTAssertNil(abnormal.display[.leftWrist])
        tracker.reset()
        let fresh = step(0.45, 0.60)
        XCTAssertTrue(fresh.proportions.isEmpty)
        XCTAssertNotNil(fresh.display[.leftWrist])
    }

    func testNoPredictionOnLowConfidenceMissOrChangedGeometry() {
        _ = step(0, 0.45)
        _ = step(0.03, 0.46)
        let weak = step(0.06, 0.47, confidence: 0.1)
        XCTAssertEqual(weak.joints[.leftWrist]?.issues, [.lowConfidence])
        XCTAssertNil(weak.display[.leftWrist])
        _ = step(0.09, 0.45)
        _ = step(0.12, 0.46)
        XCTAssertNil(step(0.15, nil, width: 600).display[.leftWrist])
        let lost = tracker.track([], requiring: [.shoulder, .hip], crop: full, interior: full, at: 0.18)
        let quality = analyzer.update(lost, interior: full)
        XCTAssertEqual(quality.score, 0)
        XCTAssertTrue(quality.display.isEmpty)
    }
}
