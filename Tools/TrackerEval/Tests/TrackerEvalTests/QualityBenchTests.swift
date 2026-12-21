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

    func testWeakHipConfirmationIsSeparateFromStrictIdentity() throws {
        let ticks = (0..<8).map { i in
            let base = tick(i)
            let frames = base.frames.map { frame in
                FixtureFrame(width: 640, height: 480, timestamp: base.now, joints: frame.joints.map {
                    FixtureJoint(id: $0.id, x: $0.x, y: $0.y, confidence: $0.id == 3 ? 0.25 : 1)
                })
            }
            return FixtureTick(now: base.now, viewportWidth: 640, viewportHeight: 480,
                               mirror: 0, expectedIndex: 0, frames: frames)
        }
        let row = [224.0, 211.2, 224, 96, 224, 268.8]
        let labels = ReviewedBench.Labels(width: 640, height: 480,
            windows: [.init(start: 5, side: "left", samples: Array(repeating: row, count: 3))],
            selection: .init(tick: 0, x: 224, y: 182))
        let report = try ReviewedBench.run(ticks, labels: labels, exercise: .squat, model: nil, manual: true)
        XCTAssertEqual(report.tapDelayFrames, 1)
        XCTAssertEqual(report.weakHipAgreement, [5, 6, 7])
        XCTAssertEqual(report.correctIdentity, 0)
        XCTAssertEqual(report.recovered, 0)
    }

    func testLuminanceRejectsTruncatedOrExtraFrame() throws {
        let ticks = (0..<8).map { tick($0) }
        let row = [224.0, 211.2, 224, 96, 224, 268.8]
        let labels = ReviewedBench.Labels(width: 640, height: 480,
            windows: [.init(start: 5, side: "left", samples: Array(repeating: row, count: 3))])
        for bytes in [640 * 480 * 8 - 1, 640 * 480 * 9] {
            XCTAssertThrowsError(try ReviewedBench.run(ticks, labels: labels, exercise: .squat,
                                                      model: nil, luminance: Data(count: bytes)))
        }
        let result = try ReviewedBench.run(ticks, labels: labels, exercise: .squat,
                                           model: nil, luminance: Data(count: 640 * 480 * 8))
        XCTAssertEqual(result.imagePredictedTicks, 0)
        XCTAssertEqual(result.recovered, 1)
    }

    func testReviewedWristScoreUsesIndependentCoordinates() throws {
        let ticks = (0..<8).map { tick($0, target: $0 % 2) }
        func labels(wristX: Double) -> ReviewedBench.Labels {
            let sample = [wristX, 211.2, 224, 96, 224, 268.8]
            return .init(width: 640, height: 480,
                         windows: [.init(start: 5, side: "left", samples: Array(repeating: sample, count: 3))])
        }
        let good = try ReviewedBench.run(ticks, labels: labels(wristX: 224), exercise: .squat, model: nil)
        let bad = try ReviewedBench.run(ticks, labels: labels(wristX: 285), exercise: .squat, model: nil)
        XCTAssertEqual(good.correctIdentity, 3)
        XCTAssertEqual(good.recovered, 1)
        XCTAssertEqual(bad.correctIdentity, 3)
        XCTAssertEqual(bad.recovered, 0)
        XCTAssertTrue(bad.windows[0].measuredReturn)
    }

    func testReviewedSideAlignmentUsesTorsoWhenWristLabelsDisagree() throws {
        let ticks = (0..<8).map { i in
            let original = tick(i, target: i % 2)
            let frames = original.frames.map { frame in
                let joints = frame.joints.map { p in
                    FixtureJoint(id: p.id + 6, x: p.x, y: p.y, confidence: p.confidence)
                }
                return FixtureFrame(width: frame.width, height: frame.height,
                                    timestamp: frame.timestamp, joints: joints)
            }
            return FixtureTick(now: original.now, viewportWidth: original.viewportWidth,
                               viewportHeight: original.viewportHeight, mirror: original.mirror,
                               expectedIndex: original.expectedIndex, frames: frames)
        }
        let sample = [224.0, 211.2, 224, 96, 224, 268.8]
        let labels = ReviewedBench.Labels(width: 640, height: 480,
                                         windows: [.init(start: 5, side: "left",
                                                         samples: Array(repeating: sample, count: 3))])
        let strict = try ReviewedBench.run(ticks, labels: labels, exercise: .squat, model: nil)
        let aligned = try ReviewedBench.run(ticks, labels: labels, exercise: .squat, model: nil, alignSides: true)
        XCTAssertEqual(strict.unresolvedSelected, 3)
        XCTAssertEqual(aligned.torsoSideRealignments, 3)
        XCTAssertEqual(aligned.correctIdentity, 3)
        XCTAssertEqual(aligned.recovered, 1)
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
        XCTAssertEqual(report.correctedPairs, 1)
        XCTAssertEqual(report.delayedRecovered, 1)
        XCTAssertGreaterThan(report.jitterReduction, 0.5)
    }

    func testDelayedRepairCannotCreditLivePrediction() throws {
        var bench = QualityBench()
        let sequence = (0..<8).map { i -> FixtureTick in
            let t = tick(i, target: i % 2)
            var frames = t.frames
            let f = frames[t.expectedIndex]
            let joints = f.joints.map { j in
                FixtureJoint(id: j.id, x: j.id == 2 ? j.x + Double(max(i - 4, 0)) * 0.04 : j.x,
                             y: j.y, confidence: j.confidence)
            }
            frames[t.expectedIndex] = FixtureFrame(width: f.width, height: f.height,
                                                    timestamp: t.now, joints: joints)
            return FixtureTick(now: t.now, viewportWidth: t.viewportWidth, viewportHeight: t.viewportHeight,
                               mirror: t.mirror, expectedIndex: t.expectedIndex, frames: frames)
        }
        try bench.add(sequence)
        let report = try bench.summary()
        XCTAssertEqual(report.gaps, 1)
        XCTAssertEqual(report.recovered, 0)
        XCTAssertEqual(report.delayedRecovered, 1)
    }

    func testTemporalModeCountsFallbackInDenominator() throws {
        var bench = QualityBench(temporalWrist: true)
        // This fixture has no elbow, so only the geometric fallback is eligible.
        try bench.add((0..<10).map { tick($0, target: $0 % 2) })
        let result = try bench.summary()
        XCTAssertTrue(result.temporalWrist)
        XCTAssertEqual(result.modelTicks, 0)
        XCTAssertEqual(result.gaps, 1)
        XCTAssertEqual(result.recovered, 1)
    }

    func testWrongRunsBreakAtAbsentLabelsAndVideoBoundaries() throws {
        var bench = QualityBench()
        try bench.add([tick(0), tick(1), tick(2, target: 1), tick(3, target: -1), tick(4, target: 1)])
        try bench.add([tick(0), tick(1), tick(2, target: 1)])
        let report = try bench.summary()
        XCTAssertEqual(report.wrong, 5)
        XCTAssertEqual(report.wrongRuns, 3)
        XCTAssertEqual(report.longestWrongRun, 2)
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
