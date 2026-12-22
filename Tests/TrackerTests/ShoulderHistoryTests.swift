import XCTest
@testable import SkeletonMotionTracker

final class ShoulderHistoryTests: XCTestCase {
    private let region = Region(x: 0, y: 0, width: 1, height: 1)
    private func pose(_ right: Double = 0.45, left: Double = 0.42, shift: Double = 0) -> Frame {
        func p(_ x: Double, _ y: Double) -> Sample {
            Sample(x: x + shift, y: y, confidence: 0.9)
        }
        return Frame(width: 640, height: 360, timestamp: 0, samples: [
            .leftShoulder: p(0.55, left), .rightShoulder: p(0.55, right),
            .leftHip: p(0.38, 0.48), .rightHip: p(0.38, 0.51),
            .leftKnee: p(0.22, 0.5), .rightKnee: p(0.22, 0.53),
            .leftWrist: p(0.55, 0.8), .rightWrist: p(0.55, 0.83)])
    }

    func testIsolatedAndRepeatedJumpDoNotMoveReference() {
        var history = ShoulderHistory()
        for (i, y) in [0.45, 0.45, 0.29, 0.29, 0.45].enumerated() {
            let joint = history.check(pose(y), in: region, at: Double(i) / 30)
            XCTAssertEqual(joint, y == 0.29 ? .rightShoulder : nil)
        }
    }

    func testFastCoherentMotionTranslationAndGap() {
        for frame in [pose(0.29, left: 0.26), pose(0.29, shift: 0.16)] {
            var history = ShoulderHistory()
            for time in [0.0, 0.03] { XCTAssertNil(history.check(pose(), in: region, at: time)) }
            XCTAssertNil(history.check(frame, in: region, at: 0.06))
            XCTAssertNil(history.check(pose(0.29, left: 0.1), in: region, at: 1))
        }
    }

    func testOmitOnlyBadMeasurementAndReset() {
        var tracker = SubjectTracker(acquisitionExercise: .pushUp)
        func track(_ frame: Frame, _ time: Double) -> TrackingResult {
            tracker.track([frame], requiring: [.shoulder, .hip, .knee], crop: region, interior: region, at: time)
        }
        let first = track(pose(), 0)
        _ = track(pose(), 0.03)
        let jump = track(pose(0.58, left: 0.39), 0.10)
        XCTAssertEqual(jump.rejectedShoulder, .rightShoulder)
        XCTAssertNil(jump.pose?[.rightShoulder])
        XCTAssertFalse(jump.complete)
        XCTAssertNotNil(jump.pose?[.leftShoulder])
        let next = track(pose(), 0.17)
        XCTAssertEqual(next.lockID, first.lockID)
        XCTAssertNotNil(next.pose?[.rightShoulder])
        tracker.reset()
        let fresh = track(pose(0.58, left: 0.39), 0.20)
        XCTAssertNotEqual(fresh.lockID, first.lockID)
        XCTAssertNotNil(fresh.pose?[.rightShoulder])
    }

    func testOverlappingTapCannotBorrowHistory() {
        var tracker = SubjectTracker(acquisitionExercise: .pushUp)
        for time in [0.0, 0.03] {
            XCTAssertNotNil(tracker.track([pose()], requiring: [.shoulder, .hip, .knee],
                                          crop: region, interior: region, at: time).lockID)
        }
        var tap = SubjectTap(x: 0.465, y: 0.45)
        XCTAssertNil(tap.update(&tracker, in: [pose(), pose()], requiring: [.shoulder, .hip, .knee],
                                crop: region, interior: region, at: 0.06))
        XCTAssertTrue(tap.finished)
    }
}
