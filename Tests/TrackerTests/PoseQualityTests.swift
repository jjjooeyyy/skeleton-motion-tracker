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

    func testSquatGripNeedsTwoStableMeasurementsAndExpires() {
        analyzer = PoseQualityAnalyzer(exercise: .squat)
        _ = step(0, 0.4, confidence: 0.55)
        XCTAssertNil(step(0.03, nil).display[.leftWrist])
        _ = step(0.06, 0.4, confidence: 0.55)
        _ = step(0.09, 0.41, confidence: 0.55)
        for t in [0.12, 0.15] {
            let quality = step(t, nil)
            guard case let .predicted(x, _, _) = quality.display[.leftWrist] else {
                return XCTFail("Expected a short display-only grip prediction")
            }
            XCTAssertEqual(x, 0.41, accuracy: 0.0001)
            XCTAssertEqual(quality.joints[.leftWrist]?.score, 0)
        }
        XCTAssertNil(step(0.18, nil).display[.leftWrist])
        tracker.reset()
        _ = step(1, 0.4, confidence: 0.55)
        _ = step(1.03, 0.46, confidence: 0.55)
        XCTAssertNil(step(1.06, nil).display[.leftWrist])
    }

    func testWristPatchUsesStrideAndRejectsBlankImagesAndStaleLocks() {
        func track(_ t: Double, measured: Bool, shift: Int?, truncated: Bool = false) -> PoseQuality {
            var samples: [Joint: Sample] = [
                .leftShoulder: .init(x: 0.3, y: 0.2, confidence: 1),
                .leftHip: .init(x: 0.3, y: 0.6, confidence: 1)]
            if measured { samples[.leftWrist] = .init(x: 0.5, y: 0.5, confidence: 0.6) }
            let frame = Frame(width: 100, height: 100, timestamp: t, samples: samples)
            let result = tracker.track([frame], requiring: [.shoulder, .hip], crop: full, interior: full, at: t)
            var pixels = [UInt8](repeating: 0, count: 11200)
            if let shift {
                for y in 46...54 {
                    for x in 46...54 { pixels[y * 112 + x + shift] = UInt8((x * 71 + y * 43) % 251) }
                }
            }
            if truncated { pixels.removeLast() }
            return pixels.withUnsafeBufferPointer {
                analyzer.update(result, interior: full, luminance: $0, bytesPerRow: 112)
            }
        }
        _ = track(0, measured: true, shift: 0)
        let moved = track(0.03, measured: false, shift: 3)
        XCTAssertEqual(moved.imagePredictions, [.leftWrist])
        XCTAssertEqual(moved.joints[.leftWrist]?.score, 0)
        guard case let .predicted(x, _, _) = moved.display[.leftWrist] else { return XCTFail() }
        XCTAssertEqual(x, 0.53, accuracy: 0.0001)
        XCTAssertTrue(track(0.06, measured: false, shift: nil).imagePredictions.isEmpty)
        XCTAssertTrue(track(0.09, measured: false, shift: 3).imagePredictions.isEmpty)
        _ = track(0.12, measured: true, shift: 0)
        XCTAssertTrue(track(0.15, measured: false, shift: 3, truncated: true).imagePredictions.isEmpty)
        tracker.reset()
        XCTAssertTrue(track(0.18, measured: false, shift: 3).imagePredictions.isEmpty)
    }

    func testSquatUprightForearmAdjustmentPreservesMeasurement() {
        analyzer = PoseQualityAnalyzer(exercise: .squat)
        let samples: [Joint: Sample] = [
            .leftShoulder: .init(x: 0.3, y: 0.2, confidence: 1),
            .leftHip: .init(x: 0.3, y: 0.6, confidence: 1),
            .leftElbow: .init(x: 0.4, y: 0.36, confidence: 1),
            .leftWrist: .init(x: 0.4, y: 0.2, confidence: 1)]
        let frame = Frame(width: 480, height: 480, timestamp: 0, samples: samples)
        let result = tracker.track([frame], requiring: [.shoulder, .hip], crop: full, interior: full, at: 0)
        let quality = analyzer.update(result, interior: full)
        XCTAssertEqual(result.pose?[.leftWrist]?.y, 0.2)
        guard case .smoothed(let wrist) = quality.display[.leftWrist] else { return XCTFail() }
        XCTAssertEqual(wrist.y, 0.168, accuracy: 0.0001)
    }

    #if canImport(CoreML)
    func testExerciseProfileRoutesSquatAndPushUp() throws {
        for exercise in [PoseQualityAnalyzer.Exercise.squat, .pushUp] {
            tracker.reset()
            analyzer = PoseQualityAnalyzer(tcn: try WristTCN(exercise: exercise), exercise: exercise)
            for i in 0..<16 {
                _ = step(Double(i) / 30, 0.42 + Double(i) * 0.002)
            }
            let result = step(16.0 / 30, nil)
            XCTAssertNotNil(result.display[.leftWrist])
            XCTAssertEqual(result.temporalPredictions.contains(.leftWrist), exercise == .pushUp)
            XCTAssertEqual(result.joints[.leftWrist]?.score, 0)
        }
    }

    func testBundledTCNUsesMeasuredHistoryOnly() throws {
        analyzer = PoseQualityAnalyzer(tcn: try WristTCN())
        for i in 0..<16 {
            let q = step(Double(i) / 30, 0.42 + Double(i) * 0.002)
            XCTAssertTrue(q.temporalPredictions.isEmpty)
        }
        let reference = [(0.4496250908821821, 0.3964916929602623), (0.45048283115029336, 0.3940745130181313)]
        for (i, expected) in reference.enumerated() {
            let result = step(Double(i + 16) / 30, nil)
            XCTAssertEqual(result.temporalPredictions, [.leftWrist])
            XCTAssertEqual(result.joints[.leftWrist]?.score, 0)
            guard case let .predicted(x, y, _) = result.display[.leftWrist] else {
                return XCTFail("Missing local prediction")
            }
            XCTAssertEqual(x, expected.0, accuracy: 0.0001)
            XCTAssertEqual(y, expected.1, accuracy: 0.0001)
        }
        XCTAssertTrue(step(18.0 / 30, nil).temporalPredictions.isEmpty)
        tracker.reset()
        _ = step(1, 0.44)
        _ = step(1.03, 0.45)
        XCTAssertTrue(step(1.06, nil).temporalPredictions.isEmpty)
    }
    #endif

    func testTemporalWristMatchesTrainingReferenceAndStaysDisplayOnly() {
        analyzer = PoseQualityAnalyzer(temporalWrist: true)
        for _ in 0..<2 {
            tracker.reset()
            _ = step(0, 0.43)
            _ = step(1.0 / 30, 0.44)
            _ = step(2.0 / 30, 0.45)
            // Equal blend with independent NumPy forward pass with a 4:3 frame and constant arm.
            for (index, expected) in [0.45840089515, 0.46582479175].enumerated() {
                let report = step(Double(index + 3) / 30, nil)
                XCTAssertEqual(report.temporalPredictions, [.leftWrist])
                XCTAssertEqual(report.joints[.leftWrist]?.score, 0)
                guard case let .predicted(x, _, _) = report.display[.leftWrist] else {
                    return XCTFail("Expected model output")
                }
                XCTAssertEqual(x, expected, accuracy: 1e-8)
            }
            XCTAssertTrue(step(5.0 / 30, nil).temporalPredictions.isEmpty)
        }
    }

    func testTemporalFallbackOnShortHistoryAndSlowFrames() {
        analyzer = PoseQualityAnalyzer(temporalWrist: true)
        _ = step(0, 0.43)
        _ = step(0.03, 0.44)
        XCTAssertTrue(step(0.06, nil).temporalPredictions.isEmpty)
        _ = step(0.12, 0.44)
        _ = step(0.18, 0.45)
        _ = step(0.24, 0.46)
        let report = step(0.30, nil)
        XCTAssertTrue(report.temporalPredictions.isEmpty)
        XCTAssertNotNil(report.display[.leftWrist])
    }

    func testReturnRepairsTwoMissingDisplaysWithoutScoringThem() throws {
        _ = step(0, 0.42)
        _ = step(0.03, 0.43)
        let first = step(0.06, nil)
        XCTAssertTrue(first.wristCorrections.isEmpty)
        XCTAssertEqual(first.joints[.leftWrist]?.score, 0)
        XCTAssertTrue(step(0.09, nil).wristCorrections.isEmpty)
        let result = step(0.12, 0.46)
        let corrections = try XCTUnwrap(result.wristCorrections[.leftWrist])
        XCTAssertEqual(corrections.map(\.timestamp), [0.06, 0.09])
        XCTAssertEqual(corrections.first?.x ?? 0, 0.44, accuracy: 0.0001)
        XCTAssertEqual(corrections.last?.x ?? 0, 0.45, accuracy: 0.0001)
        guard case let .smoothed(measured) = result.display[.leftWrist] else {
            return XCTFail("Expected measured wrist on return")
        }
        XCTAssertEqual(measured.x, 0.46)
        XCTAssertTrue(step(0.15, 0.47).wristCorrections.isEmpty)
    }

    func testCorrectionRequiresContinuousLockAndReliableEndpoints() {
        for variant in 0..<5 {
            tracker.reset()
            _ = step(0, 0.42)
            _ = step(0.02, 0.43)
            _ = step(0.04, nil)
            switch variant {
            case 0: tracker.reset()
            case 1: _ = step(0.05, 0.43, confidence: 0.2)
            case 2:
                _ = step(0.05, nil)
                _ = step(0.06, nil)
            case 3: break
            default: break
            }
            let result = step(variant == 3 ? 0.13 : 0.08, 0.45, confidence: variant == 4 ? 0.6 : 1)
            XCTAssertTrue(result.wristCorrections.isEmpty)
        }
    }

    func testLosingFarSideDoesNotMoveStationaryWrist() {
        for i in 0...2 {
            let t = Double(i) / 30
            var samples: [Joint: Sample] = [
                .rightShoulder: Sample(x: 0.6, y: 0.2, confidence: 1),
                .rightElbow: Sample(x: 0.6, y: 0.4, confidence: 1),
                .rightHip: Sample(x: 0.6, y: 0.6, confidence: 1)]
            if i < 2 {
                samples[.leftShoulder] = Sample(x: 0.4, y: 0.2, confidence: 1)
                samples[.leftHip] = Sample(x: 0.4, y: 0.6, confidence: 1)
                samples[.rightWrist] = Sample(x: 0.7, y: 0.4, confidence: 1)
            }
            let frame = Frame(width: 640, height: 480, timestamp: t, samples: samples)
            let result = tracker.track([frame], requiring: [.shoulder, .hip], crop: full, interior: full, at: t)
            let quality = analyzer.update(result, interior: full)
            if i == 2 {
                guard case let .predicted(x, _, _) = quality.display[.rightWrist] else {
                    return XCTFail("Expected a right wrist prediction")
                }
                XCTAssertEqual(x, 0.7, accuracy: 0.0001)
            }
        }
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

    func testContinuousFastMotionBlurAdvancesAnchorWithoutJumpRejection() {
        // 30 fps smooth fast wrist (3.0 H/s = 0.10 H/frame), matching synth_fast_blur.txt:
        // f0/f5 conf=0.80, f1-f4 motion-blurred conf=0.45 -> continuous tracking must advance
        // the history anchor so f4 (cumulative 0.40 H > 0.35 H from f0) is not falsely rejected.
        var localTracker = SubjectTracker()
        var localAnalyzer = PoseQualityAnalyzer()
        let sequence: [(y: Double, conf: Float)] = [
            (0.20, 0.80), (0.30, 0.45), (0.40, 0.45),
            (0.50, 0.45), (0.60, 0.45), (0.70, 0.80),
        ]
        for (i, entry) in sequence.enumerated() {
            let t = Double(i) / 30.0
            let samples: [Joint: Sample] = [
                .leftShoulder: .init(x: 0.45, y: 0.25, confidence: 0.90),
                .leftElbow: .init(x: 0.42, y: 0.35, confidence: 0.90),
                .leftWrist: .init(x: 0.40, y: entry.y, confidence: entry.conf),
                .leftHip: .init(x: 0.46, y: 0.55, confidence: 0.90),
                .leftKnee: .init(x: 0.46, y: 0.75, confidence: 0.90),
                .leftAnkle: .init(x: 0.46, y: 0.90, confidence: 0.90),
                .rightShoulder: .init(x: 0.55, y: 0.25, confidence: 0.90),
                .rightElbow: .init(x: 0.58, y: 0.35, confidence: 0.90),
                .rightWrist: .init(x: 0.60, y: 0.45, confidence: 0.90),
                .rightHip: .init(x: 0.54, y: 0.55, confidence: 0.90),
                .rightKnee: .init(x: 0.54, y: 0.75, confidence: 0.90),
                .rightAnkle: .init(x: 0.54, y: 0.90, confidence: 0.90),
            ]
            let frame = Frame(width: 640, height: 360, timestamp: t, samples: samples)
            let result = localTracker.track([frame], requiring: [.shoulder, .hip, .knee],
                                            crop: full, interior: full, at: t)
            let quality = localAnalyzer.update(result, interior: full)
            XCTAssertTrue(quality.joints[.leftWrist]?.issues.isEmpty == true,
                          "Frame \(i) should pass without jump/speed rejection: \(String(describing: quality.joints[.leftWrist]?.issues))")
            XCTAssertGreaterThan(quality.joints[.leftWrist]?.score ?? 0, 0)
            guard case .smoothed = quality.display[.leftWrist] else {
                return XCTFail("Frame \(i) should keep smoothed display")
            }
        }
    }

    func testLowConfidenceCrossGapJumpDoesNotPoisonAnchor() {
        // Reproduces N1 f470-477 (640x360, 30 fps):
        // f470 valid anchor -> f471 excessive-speed torso false point ->
        // f472-473 low-conf (0.429-0.464) false points across rejection gap ->
        // f474-477 high-conf return must not suffer cascading .jump/.excessiveSpeed rejections.
        var localTracker = SubjectTracker()
        var localAnalyzer = PoseQualityAnalyzer()
        let sequence: [(frame: Int, px: Double, py: Double, conf: Float, expectIssues: Set<PoseQuality.Issue>)] = [
            (470, 402.3, 208.3, 0.517, []),
            (471, 296.1, 208.4, 0.455, [.excessiveSpeed]),
            (472, 294.9, 223.1, 0.464, []),
            (473, 292.6, 223.8, 0.429, []),
            (474, 423.6, 236.7, 0.701, []),
            (475, 420.2, 235.8, 0.837, []),
            (476, 421.2, 236.1, 0.875, []),
            (477, 422.3, 240.0, 0.913, []),
        ]
        for (i, entry) in sequence.enumerated() {
            let t = Double(i) / 30.0
            let samples: [Joint: Sample] = [
                .leftShoulder: .init(x: 0.50, y: 0.42, confidence: 0.68),
                .leftHip: .init(x: 0.25, y: 0.48, confidence: 0.67),
                .leftKnee: .init(x: 0.14, y: 0.62, confidence: 0.65),
                .leftWrist: .init(x: entry.px / 640.0, y: entry.py / 360.0, confidence: entry.conf),
                .rightShoulder: .init(x: 0.48, y: 0.46, confidence: 0.90),
                .rightHip: .init(x: 0.24, y: 0.52, confidence: 0.90),
                .rightKnee: .init(x: 0.13, y: 0.65, confidence: 0.90),
            ]
            let frame = Frame(width: 640, height: 360, timestamp: t, samples: samples)
            let result = localTracker.track([frame], requiring: [.shoulder, .hip],
                                            crop: full, interior: full, at: t)
            let quality = localAnalyzer.update(result, interior: full)
            XCTAssertEqual(quality.joints[.leftWrist]?.issues, entry.expectIssues,
                           "Unexpected issues on N1 frame \(entry.frame)")
            if entry.expectIssues.isEmpty {
                guard case .smoothed = quality.display[.leftWrist] else {
                    return XCTFail("Expected smoothed display on N1 frame \(entry.frame)")
                }
            }
        }
    }
}
