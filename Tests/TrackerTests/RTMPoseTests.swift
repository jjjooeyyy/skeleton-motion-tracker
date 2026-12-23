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

    func testRenderClearsPaddingPixelsAcrossCalls() throws {
        var pixelBuffer: CVPixelBuffer?
        let options = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        let status = CVPixelBufferCreate(nil, 288, 384, kCVPixelFormatType_32BGRA, options, &pixelBuffer)
        XCTAssertEqual(status, kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)

        // Seed the reusable input buffer with non-zero bytes to simulate a prior crop.
        XCTAssertEqual(CVPixelBufferLockBaseAddress(buffer, []), kCVReturnSuccess)
        let seedBase = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
        memset(seedBase, 0x7F, CVPixelBufferGetBytesPerRow(buffer) * 384)
        CVPixelBufferUnlockBaseAddress(buffer, [])

        // Render a solid bright source image using a crop extending outside x < 0 and y < 0.
        let source = CIImage(color: CIColor(red: 1, green: 0.5, blue: 0.25, alpha: 1))
            .cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        let crop = CGRect(x: -60, y: -120, width: 600, height: 800)
        let context = CIContext(options: [.cacheIntermediates: false])
        try RTMPoseDetector.render(source, crop: crop, to: buffer,
                                   context: context, colorSpace: CGColorSpaceCreateDeviceRGB())

        XCTAssertEqual(CVPixelBufferLockBaseAddress(buffer, .readOnly), kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)

        // Column 0 (x = -60..-57.9) and top row 0 (y = -120) lie strictly outside source bounds and must be zero.
        for row in [0, 10, 100, 200, 383] {
            let offset = row * stride
            XCTAssertEqual([base[offset], base[offset + 1], base[offset + 2], base[offset + 3]], [0, 0, 0, 0],
                           "Padded column 0 row \(row) retained stale pixels")
        }
        // An interior pixel mapped inside source (640x360) must contain rendered image data.
        let interiorOffset = 150 * stride + 144 * 4
        XCTAssertGreaterThan(base[interiorOffset + 2], 200)
        XCTAssertEqual(base[interiorOffset + 3], 255)
    }

    func testHistoryRemeasurementProtectionRequiresSupportedTorsoStep() throws {
        func makeBody(rightShoulderY: Double, timestamp: Double, sourceTime: Double) throws -> RTMPoseDetector.Body {
            var samples: [Joint: Sample] = [:]
            for joint in Joint.allCases {
                samples[joint] = Sample(x: 0.4, y: 0.5, confidence: 0.65)
            }
            samples[.leftShoulder] = Sample(x: 260.0 / 640.0, y: 205.0 / 360.0, confidence: 0.70)
            samples[.leftHip] = Sample(x: 155.0 / 640.0, y: 225.0 / 360.0, confidence: 0.70)
            samples[.rightShoulder] = Sample(x: 268.0 / 640.0, y: rightShoulderY / 360.0, confidence: 0.70)
            samples[.rightHip] = Sample(x: 158.0 / 640.0, y: 230.0 / 360.0, confidence: 0.70)
            let frame = Frame(width: 640, height: 360, timestamp: timestamp, samples: samples)
            return try XCTUnwrap(RTMPoseDetector.Body(frame, sourceTime: sourceTime))
        }

        // Prior came from a history box (sourceTime < pose.timestamp) with torso diagonal ~115.7 px (45% limit ~52.1 px).
        let historyPrior = try makeBody(rightShoulderY: 208.0, timestamp: 0.700, sourceTime: 0.633)
        // Candidate shifts rightShoulder upward by 68 px (> 52.1 px limit) while still passing coarse near/score/length checks.
        let shiftedCandidate = try makeBody(rightShoulderY: 140.0, timestamp: 0.733, sourceTime: 0.733)
        XCTAssertFalse(RTMPoseDetector.shouldSkipHistory(historyPrior, matchedBy: shiftedCandidate, at: 0.733))

        // Candidate with all torso joints within the 45% diagonal step limit may skip remeasurement.
        let steadyCandidate = try makeBody(rightShoulderY: 215.0, timestamp: 0.733, sourceTime: 0.733)
        XCTAssertTrue(RTMPoseDetector.shouldSkipHistory(historyPrior, matchedBy: steadyCandidate, at: 0.733))

        // Fresh (non-history) prior or > 50 ms gap keeps the original skip criteria.
        let freshPrior = try makeBody(rightShoulderY: 208.0, timestamp: 0.700, sourceTime: 0.700)
        XCTAssertTrue(RTMPoseDetector.shouldSkipHistory(freshPrior, matchedBy: shiftedCandidate, at: 0.733))
        let laterCandidate = try makeBody(rightShoulderY: 140.0, timestamp: 0.780, sourceTime: 0.780)
        XCTAssertTrue(RTMPoseDetector.shouldSkipHistory(historyPrior, matchedBy: laterCandidate, at: 0.780))
    }
}
#endif
