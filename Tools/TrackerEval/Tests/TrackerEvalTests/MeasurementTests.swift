import XCTest
@testable import TrackerEval

final class MeasurementTests: XCTestCase {
    private func arm(_ x: Double) -> FixtureFrame {
        let joints = [0, 1, 2].map { id in
            FixtureJoint(id: id, x: x, y: 0.2 + Double(id) * 0.2, confidence: 0.9)
        }
        return FixtureFrame(width: 640, height: 480, timestamp: 1, joints: joints)
    }

    private func tick(_ t: Double, _ frames: [FixtureFrame], _ expected: Int = -1) -> FixtureTick {
        FixtureTick(now: t, viewportWidth: 640, viewportHeight: 480, mirror: 0,
                    expectedIndex: expected, frames: frames)
    }

    func testRejectionsAreDisjointEvenOnRepeatedTime() {
        let a = arm(0.3)
        let ticks = [tick(1, [a]), tick(1, []), tick(1.03, [arm(0.8)]), tick(1.06, [a, a])]
        let result = Measurer.measure(fixture: "generated", ticks: ticks, groundTruth: .none,
                                      detectionMs: nil, options: MeasureOptions(exercise: .bicepCurl))
        XCTAssertEqual(result.metrics.withheldByReason, ["noDetections": 1, "geometryRejected": 1, "ambiguous": 1])
        XCTAssertEqual(result.metrics.withheldAmbiguous, 1)
        XCTAssertEqual(result.metrics.ticksWithUsableGeometry, 1)
        XCTAssertEqual(result.metrics.completeSelectedTicks, 1)
        XCTAssertNil(result.metrics.selectionErrors)
        XCTAssertTrue(result.stream.records.dropFirst().allSatisfy { $0.joints.isEmpty && !$0.usable })
    }

    func testAssertedTargetAndExerciseProfile() {
        let a = arm(0.3)
        let ticks = [tick(0, [a]), tick(0.03, [a, arm(0.8)], 1), tick(0.06, [a, a], 0)]
        let result = Measurer.measure(fixture: "generated", ticks: ticks, groundTruth: .asserted,
                                      detectionMs: nil, options: MeasureOptions(exercise: .pushUp))
        XCTAssertEqual(result.metrics.completeSelectedTicks, 0)
        XCTAssertEqual(result.metrics.selectionErrors?.wrongPerson, 1)
        XCTAssertEqual(result.metrics.selectionErrors?.missedTarget, 1)
        XCTAssertEqual(result.metrics.selectionErrors?.unexpectedSelection, 1)
        XCTAssertEqual(result.metrics.expectationMismatches, 3)
    }
}
