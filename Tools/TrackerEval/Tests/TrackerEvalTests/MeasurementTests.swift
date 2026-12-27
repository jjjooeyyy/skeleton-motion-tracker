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

    func testPushUpOverlappingShoulderAndWristOnlyFlagsAffectedElbow() {
        func record(_ exercise: ExerciseProfile, side: Int, wristX: Double,
                    confidence: Float = 0.9) -> StreamRecord {
            let joints = [
                FixtureJoint(id: side, x: 0.4, y: 0.4, confidence: 0.9),
                FixtureJoint(id: side + 1, x: 0.4, y: 0.6, confidence: 0.9),
                FixtureJoint(id: side + 2, x: wristX, y: 0.4, confidence: confidence)
            ]
            let frame = FixtureFrame(width: 640, height: 480, timestamp: 1, joints: joints)
            return Measurer.measure(fixture: "generated", ticks: [tick(1, [frame])],
                                    groundTruth: .none, detectionMs: nil,
                                    options: MeasureOptions(exercise: exercise)).stream.records[0]
        }
        for side in [0, 6] {
            let flagged = record(.pushUp, side: side, wristX: 0.418)
            XCTAssertEqual(flagged.selectedIndex, 0)
            XCTAssertEqual(flagged.suspectBends, [side == 0 ? "leftElbow" : "rightElbow"])
            XCTAssertEqual(flagged.joints.first { $0.id == side + 2 }?.x, 0.418)
            // 16 px separation exceeds 15% of 96 px despite normalized x/y units.
            XCTAssertTrue(record(.pushUp, side: side, wristX: 0.425).suspectBends.isEmpty)
            XCTAssertTrue(record(.pushUp, side: side, wristX: 0.418, confidence: 0.1).suspectBends.isEmpty)
            XCTAssertTrue(record(.bicepCurl, side: side, wristX: 0.418).suspectBends.isEmpty)
        }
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
