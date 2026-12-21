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

    func testTapSeedsOriginalIndexAndAmbiguousTapPreservesLock() {
        let left = body(0.25, at: 0)
        let right = body(0.70, at: 0)
        let pick = tracker.pickSubject(x: 0.70, y: 0.40, in: [left, right],
                                       requiring: [.shoulder, .hip, .knee],
                                       crop: region, interior: region, at: 0)
        XCTAssertEqual(pick?.detectionIndex, 1)
        XCTAssertEqual(pick?.state, .acquired)
        XCTAssertNil(tracker.pickSubject(x: 0.25, y: 0.40, in: [left, left],
                                         requiring: [.shoulder, .hip, .knee],
                                         crop: region, interior: region, at: 0.02))
        let next = step([right, left], 0.03)
        XCTAssertEqual(next.detectionIndex, 0)
        XCTAssertEqual(next.lockID, pick?.lockID)
    }

    func testPreciseTapCanUseSupportedHipWithoutBypassingAcquisition() {
        func candidate(_ hip: Float, knee: Float = 0.55) -> Frame {
            Frame(width: 960, height: 480, timestamp: 0, samples: [
                .rightShoulder: Sample(x: 0.5, y: 0.2, confidence: 0.60),
                .rightHip: Sample(x: 0.5, y: 0.6, confidence: hip),
                .rightKnee: Sample(x: 0.5, y: 0.8, confidence: knee)
            ])
        }
        func tap(_ frames: [Frame], x: Double = 0.5) -> TrackingResult? {
            tracker.pickSubject(x: x, y: 0.4, in: frames, requiring: [.shoulder, .hip, .knee],
                                crop: region, interior: region, at: 0)
        }
        let supported = candidate(0.37)
        XCTAssertEqual(supported.tapAnchors(in: region).first?.y, 0.4)
        XCTAssertTrue(candidate(0.29).tapAnchors(in: region).isEmpty)
        XCTAssertNil(tap([candidate(0.29)]))
        XCTAssertNil(tap([candidate(0.31, knee: 0.32)]))
        XCTAssertNil(tap([supported], x: 0.55)) // 0.25 torso lengths
        XCTAssertNil(tap([supported, candidate(0.8)]))
        XCTAssertEqual(tap([body(0.1, at: 0), supported], x: 0.52)?.detectionIndex, 1)
    }

    func testPreviewTapPreservesOnlyTheConfirmedPushUpTrack() {
        tracker = SubjectTracker(acquisitionExercise: .pushUp)
        let first = step([body(0.25, at: 0)], 0)
        XCTAssertNotNil(first.lockID)
        func tap(_ x: Double, _ t: Double) -> TrackingResult? {
            var gesture = SubjectTap(x: x, y: 0.4)
            return gesture.update(&tracker, in: [body(0.75, at: t), body(0.25, at: t)],
                                  requiring: [.shoulder, .hip], crop: region, interior: region, at: t)
        }
        let same = tap(0.25, 0.03)
        XCTAssertEqual(same?.detectionIndex, 1)
        XCTAssertEqual(same?.lockID, first.lockID)
        let other = tap(0.75, 0.06)
        XCTAssertEqual(other?.detectionIndex, 0)
        XCTAssertNotEqual(other?.lockID, first.lockID)
        XCTAssertNotEqual(tap(0.75, 0.24)?.lockID, other?.lockID)
    }

    func testCompressedTorsoCanWaitButCannotConfirmByItself() {
        tracker = SubjectTracker(acquisitionExercise: .pushUp)
        let short = Frame(width: 480, height: 480, timestamp: 0, samples: [
            .leftShoulder: Sample(x: 0.3, y: 0.39, confidence: 1),
            .leftHip: Sample(x: 0.3, y: 0.41, confidence: 1)])
        var gesture = SubjectTap(x: 0.3, y: 0.4)
        func update(_ frames: [Frame], _ t: Double) -> TrackingResult? {
            gesture.update(&tracker, in: frames, requiring: [.shoulder, .hip],
                           crop: region, interior: region, at: t)
        }
        XCTAssertNil(update([short], 0))
        XCTAssertFalse(gesture.finished)
        XCTAssertNil(update([body(0.3, at: 0.03)], 0.03))
        XCTAssertNotNil(update([body(0.3, at: 0.06)], 0.06))
        gesture = SubjectTap(x: 0.3, y: 0.4)
        XCTAssertNil(update([short, short], 0.10))
        XCTAssertTrue(gesture.finished)
    }

    func testTappedPushUpBridgesOnlyUniqueSupportedReturn() {
        tracker = SubjectTracker(acquisitionExercise: .pushUp)
        let a = body(0.3, at: 0)
        let first = tracker.pickSubject(x: 0.3, y: 0.4, in: [a], requiring: [.shoulder, .hip],
                                        crop: region, interior: region, at: 0)
        XCTAssertNotNil(first)
        XCTAssertEqual(step([], 0.8).state, .withheld)
        XCTAssertNil(step([body(0.3, at: 0.9, hiding: [.leftWrist])], 0.9).pose)
        XCTAssertNil(step([a, a], 1.0).pose)
        let resumed = step([body(0.8, at: 1.1), body(0.31, at: 1.1)], 1.1)
        XCTAssertEqual(resumed.detectionIndex, 1)
        XCTAssertEqual(resumed.lockID, first?.lockID)
        XCTAssertEqual(step([a], 2.7).state, .lost)
        tracker.reset()
        XCTAssertEqual(step([a], 3).state, .acquired)
        XCTAssertEqual(step([], 3.8).state, .lost)
    }

    func testTapWaitsForStrongConfirmationAfterWeakShoulderOrEmptyFrame() {
        let weak = Frame(width: 480, height: 480, timestamp: 0, samples: [
            .leftShoulder: Sample(x: 0.5, y: 0.2, confidence: 0.33),
            .leftHip: Sample(x: 0.5, y: 0.6, confidence: 0.49)])
        for first in [[weak], []] {
            var tap = SubjectTap(x: 0.5, y: 0.4)
            func update(_ frames: [Frame], _ t: Double) -> TrackingResult? {
                tap.update(&tracker, in: frames, requiring: [.shoulder, .hip],
                           crop: region, interior: region, at: t)
            }
            XCTAssertNil(update(first, 0))
            XCTAssertFalse(tap.finished)
            if first.isEmpty { XCTAssertNil(update([body(0.5, at: 0.03)], 0.03)) }
            XCTAssertEqual(update([body(0.5, at: 0.06)], 0.06)?.state, .acquired)
        }
    }

    func testTemporalTapRequiresConsistentTorsoAndExpires() {
        func weak(_ x: Double) -> Frame {
            Frame(width: 480, height: 480, timestamp: 0, samples: [
                .leftShoulder: Sample(x: x, y: 0.2, confidence: 0.72),
                .leftHip: Sample(x: x, y: 0.6, confidence: 0.26),
                .leftKnee: Sample(x: x, y: 0.8, confidence: 0.7)
            ])
        }
        var tap = SubjectTap(x: 0.5, y: 0.4)
        func update(_ frames: [Frame], _ t: Double) -> TrackingResult? {
            tap.update(&tracker, in: frames, requiring: [.shoulder, .hip, .knee],
                       crop: region, interior: region, at: t)
        }
        XCTAssertNil(update([weak(0.5)], 0))
        XCTAssertFalse(tap.finished)
        let pick = update([body(0.1, at: 0.03), weak(0.51)], 0.03)
        XCTAssertEqual(pick?.detectionIndex, 1)
        XCTAssertTrue(tap.finished)
        XCTAssertNil(update([weak(0.5)], 0.05))
        for (time, frames) in [(0.26, [weak(0.5)]), (0.12, [weak(0.59)]),
                               (0.12, [weak(0.5), weak(0.51)]), (0.10, [weak(0.5)]), (0.12, [])] {
            tap = SubjectTap(x: 0.5, y: 0.4)
            XCTAssertNil(update([weak(0.49)], 0.1))
            XCTAssertNil(update(frames, time))
            XCTAssertTrue(tap.finished)
        }
        XCTAssertEqual(step([body(0.51, at: 0.07)], 0.07).lockID, pick?.lockID)
    }

    func testExerciseAcquisitionWaitsForDistinctMotionAndKeepsOriginalIndex() {
        tracker = SubjectTracker(acquisitionExercise: .bicepCurl)
        func curl(_ x: Double, bent: Bool) -> Frame {
            Frame(width: 480, height: 480, timestamp: 0, samples: [
                .leftShoulder: Sample(x: x, y: 0.2, confidence: 1),
                .leftElbow: Sample(x: x, y: 0.36, confidence: 1),
                .leftWrist: Sample(x: bent ? x + 0.15 : x, y: bent ? 0.30 : 0.52, confidence: 1),
                .leftHip: Sample(x: x, y: 0.55, confidence: 1)
            ])
        }
        for i in 0..<4 {
            let frames = i.isMultiple(of: 2) ? [curl(0.3, bent: false), curl(0.65, bent: false)]
                                              : [curl(0.65, bent: false), curl(0.3, bent: false)]
            XCTAssertEqual(step(frames, Double(i) * 0.04).reason, .ambiguous)
        }
        let acquired = step([curl(0.3, bent: false), curl(0.65, bent: true)], 0.16)
        XCTAssertEqual(acquired.state, .acquired)
        XCTAssertEqual(acquired.detectionIndex, 1)
        let next = step([curl(0.65, bent: true), curl(0.3, bent: false)], 0.20)
        XCTAssertEqual(next.detectionIndex, 0)
        XCTAssertEqual(next.lockID, acquired.lockID)
    }

    func testPushUpAcquisitionPrefersSustainedStanceToUprightBystander() {
        tracker = SubjectTracker(acquisitionExercise: .pushUp)
        let athlete = Frame(width: 480, height: 480, timestamp: 0, samples: [
            .leftShoulder: Sample(x: 0.37, y: 0.5, confidence: 1),
            .leftElbow: Sample(x: 0.38, y: 0.59, confidence: 1),
            .leftWrist: Sample(x: 0.4, y: 0.69, confidence: 1),
            .leftHip: Sample(x: 0.55, y: 0.54, confidence: 1),
            .leftKnee: Sample(x: 0.69, y: 0.59, confidence: 1)
        ])
        for i in 0..<3 {
            XCTAssertNil(step([body(0.82, at: 0), athlete], Double(i) * 0.04).detectionIndex)
        }
        let result = step([body(0.82, at: 0), athlete], 0.12)
        XCTAssertEqual(result.state, .acquired)
        XCTAssertEqual(result.detectionIndex, 1)
    }

    func testBilateralSwapRepairsFiniteDirectMatch() {
        func body(swapped: Bool) -> Frame {
            var points: [Joint: Sample] = [:]
            for side in [0, 6] {
                let x = (side == 0) != swapped ? 0.46 : 0.54
                for (offset, y) in [(0, 0.2), (1, 0.32), (2, 0.42), (3, 0.60)] {
                    points[Joint(rawValue: UInt32(side + offset))!] = Sample(x: x, y: y, confidence: 1)
                }
            }
            return Frame(width: 480, height: 480, timestamp: 0, samples: points)
        }
        let first = step([body(swapped: false)], 0)
        let next = step([body(swapped: true)], 0.04)
        XCTAssertTrue(next.swapped)
        XCTAssertEqual(next.lockID, first.lockID)
        XCTAssertEqual(next.pose?[.leftWrist]?.x, 0.46)
        XCTAssertFalse(step([body(swapped: false)], 0.08).swapped)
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

    private func athlete(_ x: Double, scale: Double = 1, armsUp: Bool = false,
                         partial: Bool = false) -> Frame {
        var points = [Joint: Sample]()
        for side in [0, 6] {
            if partial && side == 6 { continue }
            let ys = [0.25, armsUp ? 0.16 : 0.38, armsUp ? 0.06 : 0.51, 0.55, 0.71, 0.90]
            for (offset, y) in ys.enumerated() {
                let joint = Joint(rawValue: UInt32(side + offset))!
                points[joint] = Sample(x: x + (side == 0 ? -0.08 : 0.08) * scale,
                                       y: 0.4 + (y - 0.4) * scale, confidence: 0.95)
            }
        }
        return Frame(width: 480, height: 480, timestamp: 0, samples: points)
    }

    func testLimbAgreementAllowsCrossingWithAcceleration() {
        let first = step([athlete(0.38)], 0)
        let approaching = step([athlete(0.42), athlete(0.48, armsUp: true)], 0.03)
        XCTAssertEqual(approaching.detectionIndex, 0)
        let crossing = step([athlete(0.42, armsUp: true), athlete(0.48)], 0.06)
        XCTAssertEqual(crossing.detectionIndex, 1)
        XCTAssertEqual(crossing.lockID, first.lockID)
    }

    func testZoomRecoveryAfterGapUsesPoseAndRejectsTwins() {
        let first = step([athlete(0.8)], 0)
        let rival = athlete(0.8, scale: 0.5, armsUp: true)
        let target = athlete(0.2, scale: 0.5)
        let twin = athlete(0.5, scale: 0.5)
        XCTAssertNil(step([], 0.03).pose)
        let ambiguous = step([rival, target, twin], 0.06)
        XCTAssertEqual(ambiguous.reason, .ambiguous)
        XCTAssertNil(ambiguous.pose)
        let next = step([rival, athlete(0.5, scale: 0.5, armsUp: true), target], 0.1)
        XCTAssertEqual(next.detectionIndex, 2)
        XCTAssertEqual(next.lockID, first.lockID)
        XCTAssertEqual(next.pose?[.leftShoulder]?.x ?? 0, 0.16, accuracy: 0.001)
    }

    func testSparseReferenceKeepsOrdinaryPartialMatch() {
        var points = [Joint: Sample]()
        let seed = athlete(0.8)
        for j in [Joint.leftShoulder, .rightShoulder, .leftHip, .rightHip, .leftElbow, .leftWrist] {
            points[j] = seed[j]
        }
        let first = step([Frame(width: 480, height: 480, timestamp: 0, samples: points)], 0)
        points[.leftHip] = nil
        points[.rightHip] = nil
        let cropped = Frame(width: 480, height: 480, timestamp: 0.03, samples: points)
        let crowd = [0.1, 0.25, 0.4].map { athlete($0, scale: 0.5) }
        let next = step(crowd + [cropped], 0.03)
        XCTAssertEqual(next.detectionIndex, 3)
        XCTAssertEqual(next.lockID, first.lockID)
    }

    func testPartialTorsoPreventsFalseZoomAndStaleReferenceCannotJump() {
        let crowd = [0.1, 0.25, 0.4].map { athlete($0, scale: 0.5) }
        _ = step([athlete(0.8)], 0)
        XCTAssertEqual(step(crowd + [athlete(0.8, partial: true)], 0.03).detectionIndex, 3)
        let distant = [crowd[0], athlete(0.25, scale: 0.5, armsUp: true),
                       athlete(0.4, scale: 0.5, armsUp: true)]
        XCTAssertNil(step(distant, 0.5).pose)
    }

    func testSingleShoulderNeedsConsistentSupportOnBothArms() {
        let seed = athlete(0.5)
        for inconsistent in [false, true] {
            tracker.reset()
            let start = step([seed], 0)
            var points = [Joint: Sample]()
            for key in [Joint.leftShoulder, .leftElbow, .leftWrist, .rightElbow, .rightWrist] {
                points[key] = seed[key]
            }
            if inconsistent { points[.rightWrist] = Sample(x: 0.9, y: 0.5, confidence: 1) }
            let partial = Frame(width: 480, height: 480, timestamp: 0.03, samples: points)
            let next = step([athlete(0.9), partial], 0.03)
            XCTAssertEqual(next.detectionIndex, inconsistent ? nil : 1)
            XCTAssertEqual(next.lockID, start.lockID)
            XCTAssertNil(next.pose?[.leftHip])
        }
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
