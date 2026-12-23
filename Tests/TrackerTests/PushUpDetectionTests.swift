@testable import SkeletonMotionTracker
import XCTest

final class PushUpDetectionTests: XCTestCase {
    private let full = Region(x: 0, y: 0, width: 1, height: 1)

    private func athlete(_ time: Double = 0, wrist: Double? = 0.42,
                         confidence: Float = 0.9, fragment: Bool = false) -> Frame {
        var samples: [Joint: Sample] = [
            .leftShoulder: .init(x: 0.4, y: 0.4, confidence: confidence),
            .leftElbow: .init(x: 0.43, y: 0.52, confidence: confidence)]
        if let wrist { samples[.leftWrist] = .init(x: wrist, y: 0.65, confidence: confidence) }
        if !fragment {
            samples[.leftHip] = .init(x: 0.65, y: 0.45, confidence: confidence)
            samples[.leftKnee] = .init(x: 0.78, y: 0.49, confidence: confidence)
        }
        return Frame(width: 480, height: 480, timestamp: time, samples: samples)
    }

    func testRedetectionReplacesOnlyUniqueTorsoOrMatchingFragment() {
        let weak = athlete(confidence: 0.5)
        let clear = athlete()
        for primary in [weak, athlete(fragment: true)] {
            let result = PushUpDetection.merge([primary], alternatives: [[clear], [weak]])
            XCTAssertEqual(result.count, 1)
            XCTAssertEqual(result.first?[.leftHip]?.confidence, 0.9)
        }
        let ambiguous = PushUpDetection.merge([weak, weak], alternatives: [[clear]])
        XCTAssertEqual(ambiguous.count, 2)
        XCTAssertEqual(ambiguous.first?[.leftHip]?.confidence, 0.5)
        XCTAssertEqual(PushUpDetection.merge([], alternatives: [[clear]]).count, 1)
    }

    func testPlantedContactIsDisplayOnlyAndNeverChainedAcrossLoss() {
        var tracker = SubjectTracker(acquisitionExercise: .pushUp)
        var analyzer = PoseQualityAnalyzer(exercise: .pushUp)
        func tick(_ index: Int, _ wrist: Double?) -> PoseQuality {
            let time = Double(index) / 30
            let result = tracker.track([athlete(time, wrist: wrist, confidence: 0.6)],
                                       requiring: [.shoulder, .hip], crop: full, interior: full, at: time)
            return analyzer.update(result, interior: full)
        }
        for i in 0..<6 { _ = tick(i, i == 5 ? 0.43 : 0.42) }
        for i in [6, 7] {
            let quality = tick(i, nil)
            guard case .predicted(let x, let y, _) = quality.display[.leftWrist] else {
                return XCTFail("Expected support estimate")
            }
            XCTAssertEqual(x, 0.42, accuracy: 0.0001)
            XCTAssertEqual(y, 0.65, accuracy: 0.0001)
            XCTAssertEqual(quality.joints[.leftWrist]?.score, 0)
        }
        XCTAssertNil(tick(8, nil).display[.leftWrist])
        tracker.reset()
        XCTAssertNil(tick(9, nil).display[.leftWrist])
    }

    func testSlidingHandDoesNotStickToFloor() {
        var window = SkeletonWindow()
        for i in 0...6 {
            var samples: [Joint: Sample] = [
                .leftShoulder: .init(x: 0.4, y: 0.4, confidence: 1),
                .leftHip: .init(x: 0.65, y: 0.45, confidence: 1)]
            if i < 6 {
                samples[.leftWrist] = .init(x: 0.42 + 0.014 * Double(max(0, i - 3)), y: 0.65, confidence: 1)
            }
            window.append(samples, at: Double(i) / 30)
        }
        let predicted = window.contact(.leftWrist, aspect: 1)
        XCTAssertEqual(predicted?.x ?? -1, 0.462, accuracy: 0.00001)
        XCTAssertFalse(window.planted(.leftWrist, aspect: 1, pushUp: true))
    }

    func testSlowSlideUsesOnlyConsecutiveMeasurements() {
        var window = SkeletonWindow()
        for i in 0..<5 {
            window.append([.leftShoulder: .init(x: 0.4, y: 0.4, confidence: 1),
                           .leftHip: .init(x: 0.65, y: 0.45, confidence: 1),
                           .leftWrist: .init(x: 0.4 + Double(i) * 0.006, y: 0.65, confidence: 1)],
                          at: Double(i) / 30)
        }
        for i in 5...6 {
            window.append([:], at: Double(i) / 30)
            XCTAssertEqual(window.contact(.leftWrist, aspect: 1)?.x ?? -1, 0.43, accuracy: 0.00001)
        }
        window.append([:], at: 7.0 / 30)
        XCTAssertNil(window.contact(.leftWrist, aspect: 1))
    }

    func testKneelingHelperCannotWinCrowdLock() {
        var tracker = SubjectTracker(acquisitionExercise: .pushUp)
        let helper = Frame(width: 480, height: 480, timestamp: 0, samples: [
            .leftShoulder: .init(x: 0.4, y: 0.4, confidence: 1),
            .leftElbow: .init(x: 0.4, y: 0.55, confidence: 1),
            .leftWrist: .init(x: 0.4, y: 0.7, confidence: 1),
            .leftHip: .init(x: 0.6, y: 0.45, confidence: 1),
            .leftKnee: .init(x: 0.6, y: 0.7, confidence: 1),
            .leftAnkle: .init(x: 0.8, y: 0.7, confidence: 1)])
        let empty = Frame(width: 480, height: 480, timestamp: 0, samples: [:])
        for i in 0..<8 {
            XCTAssertNil(tracker.select([helper, empty], requiring: [.shoulder, .hip],
                                        crop: full, interior: full, at: Double(i) / 30))
        }
    }

    func testFrontalStanceWaitsForConsistentFrames() {
        var tracker = SubjectTracker(acquisitionExercise: .pushUp)
        let front = Frame(width: 480, height: 480, timestamp: 0, samples: [
            .leftShoulder: .init(x: 0.4, y: 0.3, confidence: 1),
            .rightShoulder: .init(x: 0.6, y: 0.3, confidence: 1),
            .leftHip: .init(x: 0.45, y: 0.45, confidence: 1),
            .rightHip: .init(x: 0.55, y: 0.45, confidence: 1),
            .leftKnee: .init(x: 0.47, y: 0.5, confidence: 1),
            .rightKnee: .init(x: 0.53, y: 0.5, confidence: 1),
            .leftWrist: .init(x: 0.35, y: 0.75, confidence: 1),
            .rightWrist: .init(x: 0.65, y: 0.75, confidence: 1)])
        for i in 0..<4 {
            let result = tracker.select([front], requiring: [.shoulder, .hip],
                                        crop: full, interior: full, at: Double(i) * 0.04)
            XCTAssertEqual(result, i == 3 ? 0 : nil)
        }
    }

    func testUprightObserverDoesNotPreventExplicitTap() {
        var tracker = SubjectTracker(acquisitionExercise: .pushUp)
        let upright = Frame(width: 480, height: 480, timestamp: 0, samples: [
            .leftShoulder: .init(x: 0.4, y: 0.2, confidence: 1),
            .leftHip: .init(x: 0.4, y: 0.5, confidence: 1),
            .rightShoulder: .init(x: 0.48, y: 0.2, confidence: 1),
            .rightHip: .init(x: 0.48, y: 0.5, confidence: 1),
            .rightWrist: .init(x: 0.41, y: 0.4, confidence: 1)])
        XCTAssertNil(tracker.select([upright], requiring: [.shoulder, .hip], crop: full, interior: full, at: 0))
        XCTAssertNotNil(tracker.pickSubject(x: 0.4, y: 0.35, in: [upright], requiring: [.shoulder, .hip],
                                            crop: full, interior: full, at: 0.03))
    }

    func testMultiPersonPushUpCompetitionRequiresVisibleKnee() {
        func pushUpPose(xOffset: Double, elbowBend: Double, kneeConfidence: Float, at time: Double) -> Frame {
            // Horizontal torso with arm descending to floor; elbowBend shifts elbow outward to change elbow angle.
            let shoulderX = xOffset
            let elbowX = xOffset + elbowBend
            let samples: [Joint: Sample] = [
                .leftShoulder: .init(x: shoulderX, y: 0.40, confidence: 0.9),
                .leftElbow: .init(x: elbowX, y: 0.52, confidence: 0.9),
                .leftWrist: .init(x: shoulderX, y: 0.65, confidence: 0.9),
                .leftHip: .init(x: shoulderX + 0.22, y: 0.44, confidence: 0.9),
                .leftKnee: .init(x: shoulderX + 0.36, y: 0.48, confidence: kneeConfidence),
            ]
            return Frame(width: 640, height: 360, timestamp: time, samples: samples)
        }

        // Case 1: Two people in push-up stance; moving candidate has weak knee (< 0.38) -> must defer (nil), not pick runner-up.
        var multiTracker = SubjectTracker(acquisitionExercise: .pushUp)
        let bends = [0.00, 0.04, 0.09, 0.14, 0.18]
        for (i, bend) in bends.enumerated() {
            let t = Double(i) * 0.04
            let moverNoKnee = pushUpPose(xOffset: 0.52, elbowBend: bend, kneeConfidence: 0.20, at: t)
            let staticWithKnee = pushUpPose(xOffset: 0.10, elbowBend: 0.00, kneeConfidence: 0.90, at: t)
            let selected = multiTracker.select([moverNoKnee, staticWithKnee],
                                               requiring: [.shoulder, .hip], crop: full, interior: full, at: t)
            XCTAssertNil(selected, "Frame \(i): winner without confident knee must defer lock")
        }

        // Once the winning candidate has a confident knee (>= 0.38), it locks immediately.
        let tLock = 5 * 0.04
        let moverWithKnee = pushUpPose(xOffset: 0.52, elbowBend: 0.18, kneeConfidence: 0.60, at: tLock)
        let staticWithKnee = pushUpPose(xOffset: 0.10, elbowBend: 0.00, kneeConfidence: 0.90, at: tLock)
        XCTAssertEqual(multiTracker.select([moverWithKnee, staticWithKnee],
                                           requiring: [.shoulder, .hip], crop: full, interior: full, at: tLock), 0)

        // Case 2: Single push-up athlete alongside a non-push-up bystander (inPosition.count == 1)
        // still locks via the single-stance path even without a visible knee.
        var soloTracker = SubjectTracker(acquisitionExercise: .pushUp)
        let bystander = Frame(width: 640, height: 360, timestamp: 0, samples: [:])
        for i in 0..<4 {
            let t = Double(i) * 0.04
            let soloNoKnee = pushUpPose(xOffset: 0.25, elbowBend: 0.0, kneeConfidence: 0.15, at: t)
            let selected = soloTracker.select([soloNoKnee, bystander],
                                              requiring: [.shoulder, .hip], crop: full, interior: full, at: t)
            XCTAssertEqual(selected, i == 3 ? 0 : nil)
        }
    }
}
