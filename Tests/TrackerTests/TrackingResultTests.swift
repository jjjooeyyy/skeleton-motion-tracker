import SkeletonMotionTracker
import XCTest

final class TrackingResultTests: XCTestCase {
    private var tracker = SubjectTracker()
    private let region = Region(x: 0, y: 0, width: 1, height: 1)

    private func pose(_ x: Double = 0.3, otherSide: Bool = false, confidence: Float = 0.9) -> Frame {
        Frame(width: 640, height: 480, timestamp: 42, samples: [
            otherSide ? .rightShoulder : .leftShoulder: Sample(x: x, y: 0.2, confidence: confidence),
            otherSide ? .rightElbow : .leftElbow: Sample(x: x, y: 0.4, confidence: confidence),
            otherSide ? .rightWrist : .leftWrist: Sample(x: x, y: 0.6, confidence: confidence)
        ])
    }

    private func step(_ frames: [Frame], _ time: Double) -> TrackingResult {
        tracker.track(frames, requiring: [.shoulder, .elbow, .wrist], crop: region, interior: region, at: time)
    }

    func testCorrectedSamplesAreCurrentAndResetStartsNewLock() {
        let first = step([pose()], 0)
        XCTAssertEqual(first.state, .acquired)
        let next = step([pose(0.31, otherSide: true, confidence: 0.72)], 0.04)
        XCTAssertEqual(next.state, .tracking)
        XCTAssertEqual(next.lockID, first.lockID)
        XCTAssertEqual(next.detectionIndex, 0)
        XCTAssertTrue(next.swapped && next.complete && next.usable)
        XCTAssertEqual(next.pose?.timestamp, 42)
        XCTAssertEqual(next.pose?[.leftElbow]?.x, 0.31)
        XCTAssertEqual(next.pose?[.leftElbow]?.confidence, 0.72)
        XCTAssertNil(next.pose?[.rightElbow])
        tracker.reset()
        let restarted = step([pose(otherSide: true)], 0.05)
        XCTAssertNotEqual(restarted.lockID, first.lockID)
        XCTAssertFalse(restarted.swapped)
        XCTAssertNotNil(restarted.pose?[.rightElbow])
    }

    func testRejectionReasonsAndNoStalePose() {
        XCTAssertEqual(step([], 0).state, .searching)
        XCTAssertEqual(step([pose(confidence: 0.31)], 0.02).reason, .lowQuality)
        let first = step([pose()], 0.04)
        let miss = step([], 0.04)
        XCTAssertEqual(miss.state, .withheld)
        XCTAssertEqual(miss.reason, .noDetections)
        XCTAssertEqual(miss.lockID, first.lockID)
        XCTAssertFalse(miss.usable)
        XCTAssertNil(miss.pose)
        XCTAssertEqual(step([pose(confidence: 0.1)], 0.07).reason, .insufficientJoints)
        XCTAssertEqual(step([pose(0.8)], 0.08).reason, .geometryRejected)
        let ambiguous = step([pose(), pose()], 0.1)
        XCTAssertEqual(ambiguous.reason, .ambiguous)
        XCTAssertNil(ambiguous.pose)
        XCTAssertNil(ambiguous.detectionIndex)
        let lost = step([], 1)
        XCTAssertEqual(lost.state, .lost)
        XCTAssertNil(lost.lockID)
        XCTAssertNotEqual(step([pose()], 1.04).lockID, first.lockID)
    }

    func testLossInCrowdRequiresClearAcquisition() {
        let first = step([pose()], 0)
        XCTAssertEqual(step([pose(0.81), pose(0.85)], 1).state, .lost)
        let crowd = step([pose(), pose(0.7)], 1.05)
        XCTAssertEqual(crowd.reason, .ambiguous)
        XCTAssertNil(crowd.pose)
        let single = step([pose(0.7)], 1.1)
        XCTAssertEqual(single.state, .acquired)
        XCTAssertNotEqual(single.lockID, first.lockID)
    }

    func testMovingTorsoKeepsItsLimbsWhenAnotherTorsoIsCloser() {
        func body(_ x: Double, raised: Bool = false) -> Frame {
            var points = [Joint: Sample]()
            for (j, y) in [(Joint.leftShoulder, 0.3), (.leftHip, 0.6), (.leftKnee, 0.8),
                           (.leftElbow, raised ? 0.2 : 0.45), (.leftWrist, raised ? 0.1 : 0.6)] {
                points[j] = Sample(x: x, y: y, confidence: 0.95)
            }
            return Frame(width: 480, height: 480, timestamp: 0, samples: points)
        }
        _ = step([body(0.3)], 0)
        _ = step([body(0.35)], 0.04)
        let next = step([body(0.35, raised: true), body(0.4)], 0.08)
        XCTAssertEqual(next.detectionIndex, 1)
        XCTAssertEqual(next.pose?[.leftWrist]?.x, 0.4)
        XCTAssertNil(step([body(0.45), body(0.45)], 0.12).pose)
    }

    private func body(_ x: Double, at t: Double, hiding: Set<Joint> = []) -> Frame {
        var points = [Joint: Sample]()
        for (j, y) in [(Joint.leftShoulder, 0.2), (.leftElbow, 0.35), (.leftWrist, 0.5),
                       (.leftHip, 0.6), (.leftKnee, 0.8)] where !hiding.contains(j) {
            points[j] = Sample(x: x, y: y, confidence: 0.95)
        }
        return Frame(width: 480, height: 480, timestamp: t, samples: points)
    }

    func testRapidBendRequiresBothStableLegs() {
        func athlete(_ bent: Bool, moved: Bool = false) -> Frame {
            var samples = [Joint: Sample]()
            for (id, x) in [(0, 0.3), (6, 0.5)] {
                for (offset, y) in [(0, bent ? 0.7 : 0.2), (3, 0.5), (4, 0.7), (5, 0.9)] {
                    let joint = Joint(rawValue: UInt32(id + offset))!
                    samples[joint] = Sample(x: x + (moved && id == 6 && offset == 5 ? 0.2 : 0),
                                            y: y, confidence: 0.95)
                }
            }
            return Frame(width: 480, height: 480, timestamp: 0, samples: samples)
        }
        for moved in [false, true] {
            tracker.reset()
            let shape: [Landmark] = [.shoulder, .hip, .knee]
            _ = tracker.track([athlete(false)], requiring: shape, crop: region, interior: region, at: 0)
            let result = tracker.track([athlete(true, moved: moved), body(0.95, at: 0.1)],
                                       requiring: shape, crop: region, interior: region, at: 0.1)
            XCTAssertEqual(result.detectionIndex, moved ? nil : 0)
        }
    }

    func testOpposingWalkersCanTradePositionsBetweenFrames() {
        let seed = step([body(0.27, at: 0)], 0)
        for (i, x) in [0.35, 0.43, 0.51, 0.59].enumerated() {
            let t = Double(i + 1) * 0.05
            let target = body(x, at: t)
            let neighbor = body(0.94 - x, at: t)
            let frames = i.isMultiple(of: 2) ? [target, neighbor] : [neighbor, target]
            let result = step(frames, t)
            XCTAssertEqual(result.detectionIndex, i % 2, "frame \(i)")
            XCTAssertEqual(result.lockID, seed.lockID)
        }
    }

    func testCrossingDoesNotTransferLockToRemainingNeighbor() {
        let seed = step([body(0.25, at: 0)], 0)
        XCTAssertEqual(step([body(0.48, at: 0.05), body(0.32, at: 0.05)], 0.05).detectionIndex, 1)
        // The remaining bystander is inside the ordinary movement budget.
        let hidden = step([body(0.48, at: 0.1)], 0.1)
        XCTAssertNil(hidden.detectionIndex)
        XCTAssertEqual(hidden.lockID, seed.lockID)
        let back = step([body(0.48, at: 0.15), body(0.37, at: 0.15)], 0.15)
        XCTAssertEqual(back.detectionIndex, 1)
        XCTAssertEqual(back.lockID, seed.lockID)
    }

    func testReappearanceNeedsTwoRecentPointsAndCannotInventPositions() {
        for delay in [0.10, 0.65] {
            tracker.reset()
            let initial = step([body(0.3, at: 0)], 0)
            let partial = body(0.3, at: 0.04, hiding: [.leftWrist, .leftHip, .leftKnee])
            _ = step([partial, body(0.9, at: 0.04)], 0.04)
            let returned = body(0.3, at: delay, hiding: [.leftShoulder, .leftHip, .leftKnee])
            let result = step([body(0.9, at: delay), returned], delay)
            XCTAssertEqual(result.detectionIndex, delay < 0.5 ? 1 : nil)
            XCTAssertEqual(result.lockID, initial.lockID)
            XCTAssertNil(result.pose?[.leftShoulder])
            XCTAssertFalse(result.complete)
        }
    }

    func testPartialLockIsNotExerciseReadiness() {
        let partial = tracker.track([pose()], requiring: [.shoulder, .hip, .knee],
                                    crop: region, interior: region, at: 0)
        XCTAssertTrue(partial.usable)
        XCTAssertFalse(partial.complete)
        XCTAssertNotNil(partial.pose)
        XCTAssertEqual(step([pose()], 0.03).state, .tracking)
    }

    func testAlternatingPartialViewsUseOnlyRecentVerifiedGeometry() {
        func partial(_ hidden: Joint, wrist: Double = 0.3) -> Frame {
            let arm = pose()
            var points = [Joint: Sample]()
            for joint in [Joint.leftShoulder, .leftElbow, .leftWrist] where joint != hidden {
                points[joint] = joint == .leftWrist ? Sample(x: wrist, y: 0.6, confidence: 0.9) : arm[joint]
            }
            return Frame(width: 640, height: 480, timestamp: 0, samples: points)
        }
        for delay in [0.07, 0.3] {
            tracker.reset()
            let id = step([pose()], 0).lockID
            XCTAssertFalse(step([partial(.leftWrist)], 0.03).complete)
            let result = step([partial(.leftShoulder)], delay)
            XCTAssertEqual(result.lockID, id)
            XCTAssertEqual(result.pose != nil, delay < 0.15)
            XCTAssertNil(result.pose?[.leftShoulder])
            XCTAssertFalse(result.complete)
        }
        tracker.reset()
        _ = step([pose()], 0)
        _ = step([partial(.leftWrist)], 0.03)
        XCTAssertNil(step([partial(.leftShoulder, wrist: 0.8)], 0.06).pose)
        XCTAssertNil(step([partial(.leftShoulder)], 0.08).pose)
    }

    func testProportionWarningOnlyForObservedExtremeBends() {
        let bad = Frame(width: 640, height: 480, timestamp: 1, samples: [
            .leftShoulder: Sample(x: 0.5, y: 0.2, confidence: 1),
            .leftElbow: Sample(x: 0.5, y: 0.21, confidence: 1),
            .leftWrist: Sample(x: 0.5, y: 0.55, confidence: 1),
            .rightHip: Sample(x: 0.4, y: 0.5, confidence: 1),
            .rightKnee: Sample(x: 0.4, y: 0.7, confidence: 1),
            .rightAnkle: Sample(x: 0.4, y: 0.7, confidence: 1)
        ])
        let result = step([bad], 1)
        XCTAssertEqual(result.suspectBends, [.leftElbow, .rightKnee])
        XCTAssertNotNil(result.pose)
        tracker.reset()
        XCTAssertTrue(step([pose()], 2).suspectBends.isEmpty)
        XCTAssertTrue(step([], 2.1).suspectBends.isEmpty)
    }
}
