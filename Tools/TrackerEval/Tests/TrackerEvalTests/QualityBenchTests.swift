import XCTest
@testable import TrackerEval

final class QualityBenchTests: XCTestCase {
    private func tick(_ i: Int, target: Int = 0) -> FixtureTick {
        let time = Double(i) / 30
        func person(_ x: Double) -> FixtureFrame {
            let joints = [0, 2, 3, 4].map { id in
                FixtureJoint(id: id, x: x, y: 0.2 + Double(id) * 0.12, confidence: 1)
            }
            return FixtureFrame(width: 640, height: 480, timestamp: time, joints: joints)
        }
        let a = person(0.35), b = person(0.85)
        return FixtureTick(now: time, viewportWidth: 640, viewportHeight: 480, mirror: 0,
                           expectedIndex: target, frames: i == 0 ? [a] : (i % 2 == 0 ? [a,b] : [b,a]))
    }

    func testShuffledOrderAndMask() throws {
        var bench = QualityBench()
        try bench.add((0..<10).map { tick($0, target: $0 % 2) })
        let report = try bench.summary()
        XCTAssertEqual(report.present, 9)
        XCTAssertEqual(report.correctMultiple, 9)
        XCTAssertEqual(report.switchesAway, 0)
        XCTAssertEqual(report.gaps, 1)
        XCTAssertEqual(report.accurate, 1)
        XCTAssertEqual(report.resumed, 1)
        XCTAssertEqual(report.recovered, 1)
        XCTAssertGreaterThan(report.jitterReduction, 0.5)
    }

    func testWrongPersonAndAbsentTargetAreSeparate() throws {
        var bench = QualityBench()
        try bench.add([tick(0), tick(1), tick(2, target: -1)])
        let report = try bench.summary()
        XCTAssertEqual(report.present, 1)
        XCTAssertEqual(report.wrong, 1)
        XCTAssertEqual(report.originalLockWrong, 1)
        XCTAssertEqual(report.switchesAway, 1)
        XCTAssertEqual(report.unexpected, 1)
        XCTAssertEqual(report.gaps, 0)
    }

    func testNaturalGapAndCrossingUseOnlyUnmaskedFrames() throws {
        var bench = QualityBench()
        let t = tick(1, target: 1)
        let a = t.frames[1]
        let hidden = FixtureFrame(width: a.width, height: a.height, timestamp: t.now,
                                  joints: a.joints.filter { $0.id != 2 })
        let gap = FixtureTick(now: t.now, viewportWidth: 640, viewportHeight: 480, mirror: 0,
                              expectedIndex: 1, frames: [t.frames[0], hidden])
        try bench.add([tick(0), gap, tick(2)], crossings: [1, 2])
        let report = try bench.summary()
        XCTAssertEqual(report.observedGaps, 1)
        XCTAssertEqual(report.identityRetained, 1)
        XCTAssertEqual(report.measuredReturns, 1)
        XCTAssertEqual(report.gaps, 0)
        XCTAssertEqual(report.crossingCorrect, 2)
        XCTAssertThrowsError(try bench.add([tick(0), gap], crossings: [2]))
    }

    func testCannotScoreWithoutValidLabels() {
        var bench = QualityBench()
        XCTAssertThrowsError(try bench.summary())
        XCTAssertThrowsError(try bench.add([tick(0), tick(1, target: 2)]))
        XCTAssertThrowsError(try bench.add([tick(0), tick(0)]))
        XCTAssertThrowsError(try bench.add([tick(0, target: -1), tick(1)]))
    }
}
