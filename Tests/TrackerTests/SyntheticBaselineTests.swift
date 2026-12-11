import SkeletonMotionTracker
import XCTest

// Synthetic baselines for the current tracker thresholds (TASK-A-02).
// Expectations marked CURRENT record today's behavior. Update those assertions
// when Core later locks an upper-body curl, follows a large centre/scale jump,
// or selects on the grace-expiry tick. Do not change thresholds to pass.
final class SyntheticBaselineTests: XCTestCase {
    private let crop = Region(x: 0, y: 0, width: 1, height: 1)
    private let interior = Region(x: 0.01, y: 0.01, width: 0.98, height: 0.98)
    private let required: [Landmark] = [.shoulder, .hip, .knee]

    func testCurrentBehaviorContinuousDetectionDoesNotLock() {
        var tracker = SubjectTracker()
        let end = 3.039
        for index in 0..<92 {
            let now = end * Double(index) / 91
            let frame = frame(width: 320, height: 240, at: now, points: upperBody(dx: 0.002 * sin(now * 6)))
            XCTAssertNil(tracker.select([frame], requiring: required, crop: crop, interior: interior, at: now),
                         "CURRENT: curl-like 320x240 detection at \(now) stays unlocked")
        }
    }

    func testCurrentBehaviorLargeCenterAndScaleJumpIsRejected() {
        let before = standing(dx: 0)
        let after = jumped(before, width: 640, height: 480)
        let beforeBox = torsoPixels(before, width: 640, height: 480)
        let afterBox = torsoPixels(after, width: 640, height: 480)
        let beforeDiag = diagonal(beforeBox)
        XCTAssertEqual(diagonal(afterBox) / beforeDiag, 1.757, accuracy: 1e-9)
        XCTAssertEqual(centerShift(beforeBox, afterBox) / beforeDiag, 1.298, accuracy: 1e-9)
        assertVisible(after)

        var tracker = SubjectTracker()
        let base = frame(width: 640, height: 480, at: 0, points: before)
        XCTAssertEqual(tracker.select([base], requiring: required, crop: crop, interior: interior, at: 0), 0)
        let moved = frame(width: 640, height: 480, at: 0.033, points: after)
        XCTAssertNil(tracker.select([moved], requiring: required, crop: crop, interior: interior, at: 0.033),
                     "CURRENT: a 1.298 centre shift and 1.757 scale ratio is not selected")
        let recovered = frame(width: 640, height: 480, at: 0.066, points: before)
        XCTAssertEqual(tracker.select([recovered], requiring: required, crop: crop, interior: interior, at: 0.066), 0,
                       "CURRENT: the pre-jump lock is still held")
    }

    func testCurrentBehaviorShortOcclusionRelocksWithinGrace() {
        XCTAssertEqual(SubjectTracker.lossGrace, 0.75, accuracy: 1e-9, "CURRENT loss grace")
        var tracker = SubjectTracker()
        let body = frame(width: 640, height: 480, at: 0, points: standing(dx: 0))
        XCTAssertEqual(tracker.select([body], requiring: required, crop: crop, interior: interior, at: 0), 0)
        for now in [0.23, 0.47, 0.70] {
            XCTAssertNil(tracker.select([], requiring: required, crop: crop, interior: interior, at: now),
                         "CURRENT: hole at \(now) selects nothing")
        }
        let back = frame(width: 640, height: 480, at: 0.733, points: standing(dx: 0))
        XCTAssertEqual(tracker.select([back], requiring: required, crop: crop, interior: interior, at: 0.733), 0,
                       "CURRENT: a 0.70s hole relocks on the next detection")

        var expired = SubjectTracker()
        XCTAssertEqual(expired.select([body], requiring: required, crop: crop, interior: interior, at: 0), 0)
        let grace = SubjectTracker.lossGrace
        let atGrace = frame(width: 640, height: 480, at: grace, points: standing(dx: 0))
        XCTAssertNil(expired.select([atGrace], requiring: required, crop: crop, interior: interior, at: grace),
                     "CURRENT: the grace-expiry tick is dropped even though a body is present")
        let following = frame(width: 640, height: 480, at: grace + 1.0 / 30.0, points: standing(dx: 0))
        XCTAssertEqual(expired.select([following], requiring: required, crop: crop, interior: interior, at: grace + 1.0 / 30.0),
                       0, "CURRENT: the following tick acquires again")
    }

    func testCurrentBehaviorSelectionAgreesAcrossFrameSizes() {
        let sizes = [(1280.0, 720.0), (640.0, 480.0), (320.0, 240.0), (360.0, 640.0)]
        for (width, height) in sizes {
            assertVisible(standing(dx: 0))
            assertVisible(standing(dx: 0.02))
            assertVisible(standing(dx: 0.30))
            var tracker = SubjectTracker()
            let first = frame(width: width, height: height, at: 0, points: standing(dx: 0))
            let second = frame(width: width, height: height, at: 0.05, points: standing(dx: 0.01))
            let kept = frame(width: width, height: height, at: 0.10, points: standing(dx: 0.02))
            let other = frame(width: width, height: height, at: 0.10, points: standing(dx: 0.30))
            XCTAssertEqual(tracker.select([first], requiring: required, crop: crop, interior: interior, at: 0), 0, "\(width)x\(height)")
            XCTAssertEqual(tracker.select([second], requiring: required, crop: crop, interior: interior, at: 0.05), 0, "\(width)x\(height)")
            XCTAssertEqual(tracker.select([kept, other], requiring: required, crop: crop, interior: interior, at: 0.10), 0,
                           "\(width)x\(height) keeps the continuous body")
        }
    }

    private struct Point {
        var joint: Joint
        var x: Double
        var y: Double
    }

    private struct Box {
        var minX: Double
        var minY: Double
        var maxX: Double
        var maxY: Double
    }

    private func standing(dx: Double) -> [Point] {
        [
            Point(joint: .leftShoulder, x: 0.36 + dx, y: 0.42),
            Point(joint: .rightShoulder, x: 0.44 + dx, y: 0.42),
            Point(joint: .leftHip, x: 0.37 + dx, y: 0.52),
            Point(joint: .rightHip, x: 0.43 + dx, y: 0.52),
            Point(joint: .leftKnee, x: 0.375 + dx, y: 0.60),
            Point(joint: .rightKnee, x: 0.425 + dx, y: 0.60),
        ]
    }

    private func upperBody(dx: Double) -> [Point] {
        [
            Point(joint: .leftShoulder, x: 0.36 + dx, y: 0.42),
            Point(joint: .rightShoulder, x: 0.44 + dx, y: 0.42),
            Point(joint: .leftElbow, x: 0.35 + dx, y: 0.50),
            Point(joint: .rightElbow, x: 0.45 + dx, y: 0.50),
            Point(joint: .leftWrist, x: 0.34 + dx, y: 0.58),
            Point(joint: .rightWrist, x: 0.46 + dx, y: 0.58),
        ]
    }

    private func frame(width: Double, height: Double, at timestamp: Double, points: [Point]) -> Frame {
        assertVisible(points)
        var samples: [Joint: Sample] = [:]
        for point in points {
            samples[point.joint] = Sample(x: point.x, y: point.y, confidence: 0.9)
        }
        return Frame(width: width, height: height, timestamp: timestamp, samples: samples)
    }

    private func assertVisible(_ points: [Point]) {
        for point in points {
            XCTAssertTrue(interior.contains(Sample(x: point.x, y: point.y, confidence: 0.9)),
                          "point left the interior")
        }
    }

    private func torsoPixels(_ points: [Point], width: Double, height: Double) -> Box {
        var box = Box(minX: .infinity, minY: .infinity, maxX: -.infinity, maxY: -.infinity)
        for point in points where [.leftShoulder, .rightShoulder, .leftHip, .rightHip].contains(point.joint) {
            let x = point.x * width
            let y = point.y * height
            box.minX = min(box.minX, x)
            box.minY = min(box.minY, y)
            box.maxX = max(box.maxX, x)
            box.maxY = max(box.maxY, y)
        }
        return box
    }

    private func diagonal(_ box: Box) -> Double {
        hypot(box.maxX - box.minX, box.maxY - box.minY)
    }

    private func centerShift(_ before: Box, _ after: Box) -> Double {
        hypot((after.minX + after.maxX) / 2 - (before.minX + before.maxX) / 2,
              (after.minY + after.maxY) / 2 - (before.minY + before.maxY) / 2)
    }

    private func jumped(_ source: [Point], width: Double, height: Double) -> [Point] {
        let box = torsoPixels(source, width: width, height: height)
        let cx = (box.minX + box.maxX) / 2
        let cy = (box.minY + box.maxY) / 2
        let shift = 1.298 * diagonal(box)
        return source.map { point in
            let px = point.x * width
            let py = point.y * height
            return Point(joint: point.joint,
                         x: (cx + (px - cx) * 1.757 + shift) / width,
                         y: (cy + (py - cy) * 1.757) / height)
        }
    }
}
