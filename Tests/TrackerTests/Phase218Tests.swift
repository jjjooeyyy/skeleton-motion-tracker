import XCTest
@testable import SkeletonMotionTracker

final class Phase218Tests: XCTestCase {
    private func body(_ x: Double, weakHip: Float = 1, hipY: Double = 0.5) -> Frame {
        Frame(width: 480, height: 480, timestamp: 0, samples: [
            .leftShoulder: Sample(x: x - 0.1, y: 0.5, confidence: 1),
            .rightShoulder: Sample(x: x - 0.1, y: 0.55, confidence: 1),
            .leftHip: Sample(x: x + 0.1, y: hipY, confidence: 0.7),
            .rightHip: Sample(x: x + 0.1, y: 0.55, confidence: weakHip),
            .leftKnee: Sample(x: x + 0.16, y: 0.5, confidence: 1),
            .leftWrist: Sample(x: x - 0.1, y: 0.7, confidence: 1)])
    }

    func testDeferredCrowdTapNeedsTwoAlignedHits() {
        let full = Region(x: 0, y: 0, width: 1, height: 1)
        var tracker = SubjectTracker(acquisitionExercise: .pushUp)
        var tap = SubjectTap(x: 0.5, y: 0.5)
        func update(_ frames: [Frame], _ tick: Int) -> Int? {
            tap.update(&tracker, in: frames, requiring: [.shoulder, .hip, .knee],
                       crop: full, interior: full, at: Double(tick) / 30)?.detectionIndex
        }
        let crowd = [body(0.2), body(0.8)]
        XCTAssertNil(update(crowd, 0))
        XCTAssertNil(update(crowd, 1))
        XCTAssertNil(update(crowd + [body(0.5)], 2))
        XCTAssertEqual(update([body(0.5)] + crowd, 3), 0)
        tap = SubjectTap(x: 0.5, y: 0.5)
        XCTAssertNil(update(crowd, 4))
        XCTAssertNil(update([body(0.5), body(0.51)], 5))
        XCTAssertTrue(tap.finished)
    }

    func testShortContactBoundsVerticalCorrectionAndExpires() {
        var window = SkeletonWindow()
        for (i, y) in [0.72, 0.71, 0.70, 0.70, 0.70].enumerated() {
            window.append([.leftShoulder: Sample(x: 0.4, y: 0.5, confidence: 1),
                           .leftHip: Sample(x: 0.6, y: 0.5, confidence: 1),
                           .leftWrist: Sample(x: 0.4, y: y, confidence: 1)], at: Double(i) / 30)
        }
        for i in 5...6 {
            window.append([:], at: Double(i) / 30)
            XCTAssertEqual(window.contact(.leftWrist, aspect: 1)?.y ?? 0, 0.712, accuracy: 1e-6)
        }
        window.append([:], at: 7.0 / 30)
        XCTAssertNil(window.contact(.leftWrist, aspect: 1))
    }

    #if canImport(CoreML) && canImport(Vision)
    @available(macOS 13, iOS 16, tvOS 16, *)
    func testWeakFarHipSkipsUnusableConsensus() {
        let pose = body(0.5, weakHip: 0.45)
        let other = body(0.5, weakHip: 0.45, hipY: 0.52)
        let refined = RTMPoseDetector.consensusPose(pose, alternatives: [other])
        XCTAssertEqual(refined[.leftHip]?.y ?? 0, 0.5, accuracy: 1e-6)
        XCTAssertEqual(refined[.rightHip]?.confidence, 0.45)
        XCTAssertNil(refined[.rightWrist])
        XCTAssertFalse(RTMPoseDetector.canRefine(pose))
        XCTAssertTrue(RTMPoseDetector.canRefine(body(0.5, weakHip: 0.5)))
        XCTAssertEqual(RTMPoseDetector.consensusPose(pose, alternatives: [other, other])[.leftHip]?.y, 0.5)
    }
    #endif
}
