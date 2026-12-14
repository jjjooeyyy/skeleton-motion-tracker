import XCTest
import SkeletonMotionTracker

final class DisplaySmootherTests: XCTestCase {
    private let full = Region(x: 0, y: 0, width: 1, height: 1)
    private var tracker = SubjectTracker()
    private var filter = DisplaySmoother()

    private func step(_ x: Double?, _ t: Double) -> TrackingResult {
        var joints: [Joint: Sample] = [
            .leftShoulder: Sample(x: 0.5, y: 0.2, confidence: 0.8),
            .leftHip: Sample(x: 0.5, y: 0.7, confidence: 0.8)
        ]
        if let x { joints[.leftWrist] = Sample(x: x, y: 0.4, confidence: 0.75) }
        let pose = Frame(width: 480, height: 640, timestamp: t, samples: joints)
        return tracker.track([pose], requiring: [.shoulder, .hip], crop: full, interior: full, at: t)
    }

    func testJitterAndFastMotionUseDifferentGains() throws {
        var deviations = [Double]()
        for i in 0..<60 {
            let x = i.isMultiple(of: 2) ? 0.49 : 0.51
            let result = step(x, Double(i) / 30)
            let drawn = try XCTUnwrap(filter.update(result, interior: full)[.leftWrist])
            XCTAssertEqual(result.pose?[.leftWrist]?.x, x)
            XCTAssertEqual(drawn.confidence, 0.75)
            if i >= 10 { deviations.append(abs(drawn.x - 0.5)) }
        }
        XCTAssertLessThan(deviations.reduce(0, +) / Double(deviations.count), 0.004)
        let moved = step(0.85, 2)
        XCTAssertGreaterThan(try XCTUnwrap(filter.update(moved, interior: full)[.leftWrist]).x, 0.72)
    }

    func testNoGhostJointsOrCarryAcrossResets() {
        _ = filter.update(step(0.3, 0), interior: full)
        XCTAssertNil(filter.update(step(nil, 0.03), interior: full)[.leftWrist])
        XCTAssertEqual(filter.update(step(0.7, 0.06), interior: full)[.leftWrist]?.x, 0.7)
        tracker.reset()
        XCTAssertEqual(filter.update(step(0.4, 0.09), interior: full)[.leftWrist]?.x, 0.4)
        XCTAssertEqual(filter.update(step(0.8, 0.4), interior: full)[.leftWrist]?.x, 0.8)
        let missing = tracker.track([], requiring: [.shoulder, .hip], crop: full, interior: full, at: 0.43)
        XCTAssertTrue(filter.update(missing, interior: full).isEmpty)
    }
}
