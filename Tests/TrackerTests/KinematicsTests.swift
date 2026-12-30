import Foundation
import XCTest
import SkeletonMotionTracker

final class KinematicsTests: XCTestCase {
    private let full = Region(x: 0, y: 0, width: 1, height: 1)

    private struct LoadedClip {
        let samples: [(frame: Frame, lockID: UInt64?, suspectBends: Set<Joint>)]
    }

    private func fixturesDirectory() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Tools/TrackerWeb", isDirectory: true)
    }

    private func loadFixture(_ filename: String, fps: Double,
                             width: Double = 1920, height: Double = 1080) throws -> LoadedClip {
        let url = fixturesDirectory().appendingPathComponent(filename)
        let data = try Data(contentsOf: url)
        let json = try JSONSerialization.jsonObject(with: data)

        let rawFrames: [[Any]]
        var suspectByIndex: [Int: Set<Joint>] = [:]
        if let array = json as? [[Any]] {
            rawFrames = array
        } else if let dict = json as? [String: Any],
                  let frames = dict["frames"] as? [[Any]] {
            rawFrames = frames
            if let suspectMap = dict["suspect"] as? [String: [Int]] {
                for (key, indices) in suspectMap {
                    if let idx = Int(key) {
                        suspectByIndex[idx] = Set(indices.compactMap { Joint(rawValue: UInt32($0)) })
                    }
                }
            }
        } else {
            XCTFail("Unexpected JSON structure in \(filename)")
            return LoadedClip(samples: [])
        }

        let samples: [(frame: Frame, lockID: UInt64?, suspectBends: Set<Joint>)] = rawFrames.enumerated().map { idx, pts in
            var jointMap: [Joint: Sample] = [:]
            for (j, entry) in pts.enumerated() where j < 12 {
                if let pair = entry as? [Double], pair.count == 2, let joint = Joint(rawValue: UInt32(j)) {
                    jointMap[joint] = Sample(x: pair[0] / width, y: pair[1] / height, confidence: 0.9)
                }
            }
            let frame = Frame(width: width, height: height, timestamp: Double(idx) / fps, samples: jointMap)
            return (frame: frame, lockID: 1, suspectBends: suspectByIndex[idx] ?? [])
        }
        return LoadedClip(samples: samples)
    }

    private func makeStandingFrame(timestamp: Double,
                                   width: Double = 1000,
                                   height: Double = 1000,
                                   liftPx: Double = 0,
                                   shiftXPx: Double = 0,
                                   leftElbowDeg: Double = 160,
                                   rightElbowDeg: Double = 160,
                                   leftKneeDeg: Double = 175,
                                   rightKneeDeg: Double = 175) -> Frame {
        let lSh = (460.0 + shiftXPx, 200.0 - liftPx)
        let rSh = (540.0 + shiftXPx, 200.0 - liftPx)
        let lHip = (470.0 + shiftXPx, 400.0 - liftPx)
        let rHip = (530.0 + shiftXPx, 400.0 - liftPx)
        let lEl = (lSh.0, lSh.1 + 100.0)
        let rEl = (rSh.0, rSh.1 + 100.0)
        let lRad = leftElbowDeg * .pi / 180.0
        let rRad = rightElbowDeg * .pi / 180.0
        let lWr = (lEl.0 - 100.0 * sin(lRad), lEl.1 - 100.0 * cos(lRad))
        let rWr = (rEl.0 + 100.0 * sin(rRad), rEl.1 - 100.0 * cos(rRad))

        let lKn = (lHip.0, lHip.1 + 120.0)
        let rKn = (rHip.0, rHip.1 + 120.0)
        let lKRad = leftKneeDeg * .pi / 180.0
        let rKRad = rightKneeDeg * .pi / 180.0
        let lAn = (lKn.0 - 120.0 * sin(lKRad), lKn.1 - 120.0 * cos(lKRad))
        let rAn = (rKn.0 + 120.0 * sin(rKRad), rKn.1 - 120.0 * cos(rKRad))

        func s(_ pt: (Double, Double)) -> Sample {
            Sample(x: pt.0 / width, y: pt.1 / height, confidence: 0.95)
        }

        return Frame(width: width, height: height, timestamp: timestamp, samples: [
            .leftShoulder: s(lSh), .leftElbow: s(lEl), .leftWrist: s(lWr),
            .leftHip: s(lHip), .leftKnee: s(lKn), .leftAnkle: s(lAn),
            .rightShoulder: s(rSh), .rightElbow: s(rEl), .rightWrist: s(rWr),
            .rightHip: s(rHip), .rightKnee: s(rKn), .rightAnkle: s(rAn),
        ])
    }

    func testAngularVelocityComAndSuspectOcclusionSafety() {
        var analyzer = KinematicsAnalyzer()
        let fps = 30.0
        for i in 0...15 {
            let t = Double(i) / fps
            let frame = makeStandingFrame(timestamp: t, shiftXPx: 200.0 * t, leftElbowDeg: 60.0 + 90.0 * t)
            let out = analyzer.update(frame: frame, lockID: 1, acquired: i == 0)
            XCTAssertTrue(out.validFrame)
            if i == 0 {
                XCTAssertNil(out.joints[.leftElbow]?.velocityDegPerSec)
                XCTAssertNil(out.comSpeedTorsoPerSec)
            } else {
                XCTAssertEqual(out.joints[.leftElbow]?.velocityDegPerSec ?? .nan, 90.0, accuracy: 0.05)
                XCTAssertEqual(out.comVxTorsoPerSec ?? .nan, 1.0, accuracy: 0.01)
                XCTAssertEqual(out.comSpeedTorsoPerSec ?? .nan, 1.0, accuracy: 0.01)
            }
        }

        // Flag left elbow as suspect -> withheld angle, velocity, and elbow symmetry; next clean frame has nil velocity.
        let occ = makeStandingFrame(timestamp: 16.0 / fps, leftElbowDeg: 30.0, rightElbowDeg: 150.0)
        let rOcc = analyzer.update(frame: occ, lockID: 1, suspectBends: [.leftElbow])
        XCTAssertNil(rOcc.joints[.leftElbow]?.angleDeg)
        XCTAssertNil(rOcc.joints[.leftElbow]?.velocityDegPerSec)
        XCTAssertNil(rOcc.symmetry[.elbow]?.score)
        XCTAssertNotNil(rOcc.joints[.rightElbow]?.angleDeg)

        let ret1 = makeStandingFrame(timestamp: 17.0 / fps, leftElbowDeg: 120.0, rightElbowDeg: 150.0)
        let rRet1 = analyzer.update(frame: ret1, lockID: 1)
        XCTAssertNotNil(rRet1.joints[.leftElbow]?.angleDeg)
        XCTAssertNil(rRet1.joints[.leftElbow]?.velocityDegPerSec)

        // >150ms gap resets derivatives.
        let gap = makeStandingFrame(timestamp: 17.0 / fps + 0.30, leftElbowDeg: 110.0)
        let rGap = analyzer.update(frame: gap, lockID: 1)
        XCTAssertNil(rGap.joints[.leftElbow]?.velocityDegPerSec)
        XCTAssertNil(rGap.comSpeedTorsoPerSec)
    }

    func testJumpPhysicsAndSymmetry() {
        var analyzer = KinematicsAnalyzer()
        let fps = 50.0
        var sawAirborne = false
        var landed = false
        var last: KinematicsUpdate?

        for i in 0...50 {
            let t = Double(i) / fps
            var lift = 0.0
            if t >= 0.30 - 1e-9 && t < 0.80 - 1e-9 {
                let u = (t - 0.30) / 0.50
                lift = 30.0 + 40.0 * sin(u * .pi)
            }
            let frame = makeStandingFrame(timestamp: t, liftPx: lift)
            let out = analyzer.update(frame: frame, lockID: 1, acquired: i == 0)
            if out.jump.isAirborne { sawAirborne = true }
            if out.jump.justLanded { landed = true }
            last = out
        }

        let expectedHeight = 9.80665 * 0.50 * 0.50 / 8.0
        XCTAssertTrue(sawAirborne)
        XCTAssertTrue(landed)
        XCTAssertEqual(last?.jump.jumpCount, 1)
        XCTAssertEqual(last?.jump.lastAirborneSec ?? .nan, 0.50, accuracy: 0.025)
        XCTAssertEqual(last?.jump.lastJumpHeightMeters ?? .nan, expectedHeight, accuracy: 0.03)

        // Asymmetric pose lowers bilateral symmetry.
        let asym = makeStandingFrame(timestamp: 1.02, leftElbowDeg: 160, rightElbowDeg: 70, leftKneeDeg: 90, rightKneeDeg: 170)
        let rAsym = analyzer.update(frame: asym, lockID: 1)
        XCTAssertEqual(rAsym.symmetry[.elbow]?.angleDiffDeg ?? .nan, 90.0, accuracy: 0.1)
        XCTAssertEqual(rAsym.symmetry[.elbow]?.score ?? .nan, 0.5, accuracy: 0.01)
    }

    func testRealFixturesAndTrackerPipeline() throws {
        // squat.json: grounded (0 jumps) + high knee symmetry + end-to-end SubjectTracker -> KinematicsAnalyzer.
        let squat = try loadFixture("squat.json", fps: 25.0)
        var tracker = SubjectTracker()
        var analyzer = KinematicsAnalyzer()
        var kneeSymSum = 0.0
        var kneeSymCount = 0
        var jumps = 0
        for item in squat.samples {
            let tracked = tracker.track([item.frame], requiring: [.shoulder, .hip, .knee, .ankle],
                                        crop: full, interior: full, at: item.frame.timestamp)
            let out = analyzer.update(tracked, interior: full)
            if let s = out.symmetry[.knee]?.score {
                kneeSymSum += s
                kneeSymCount += 1
            }
            jumps = out.jump.jumpCount
        }
        XCTAssertEqual(jumps, 0)
        XCTAssertGreaterThan(kneeSymCount, 100)
        XCTAssertGreaterThan(kneeSymSum / Double(kneeSymCount), 0.90)

        // fourth.json (lunge): grounded (0 jumps) + lower knee symmetry at lunge bottom.
        let lunge = try loadFixture("fourth.json", fps: 30000.0 / 1001.0)
        analyzer.reset()
        var minKneeSym = 1.0
        for (idx, item) in lunge.samples.enumerated() {
            let out = analyzer.update(frame: item.frame, lockID: item.lockID,
                                      suspectBends: item.suspectBends, acquired: idx == 0)
            if let s = out.symmetry[.knee]?.score { minKneeSym = min(minKneeSym, s) }
            XCTAssertEqual(out.jump.jumpCount, 0)
        }
        XCTAssertLessThan(minKneeSym, 0.80)

        // sixth.json (bicep curl): suspectBends frames withhold elbow angle & velocity with zero return spike.
        let curl = try loadFixture("sixth.json", fps: 30000.0 / 1001.0)
        analyzer.reset()
        var prevLSus = false
        var prevRSus = false
        var checked = 0
        for (idx, item) in curl.samples.enumerated() {
            let out = analyzer.update(frame: item.frame, lockID: item.lockID,
                                      suspectBends: item.suspectBends, acquired: idx == 0)
            let lSus = item.suspectBends.contains(.leftElbow)
            let rSus = item.suspectBends.contains(.rightElbow)
            if lSus {
                checked += 1
                XCTAssertNil(out.joints[.leftElbow]?.angleDeg)
                XCTAssertNil(out.joints[.leftElbow]?.velocityDegPerSec)
            } else if prevLSus {
                XCTAssertNil(out.joints[.leftElbow]?.velocityDegPerSec)
            }
            if rSus {
                checked += 1
                XCTAssertNil(out.joints[.rightElbow]?.angleDeg)
                XCTAssertNil(out.joints[.rightElbow]?.velocityDegPerSec)
            } else if prevRSus {
                XCTAssertNil(out.joints[.rightElbow]?.velocityDegPerSec)
            }
            prevLSus = lSus
            prevRSus = rSus
        }
        XCTAssertGreaterThanOrEqual(checked, 7)
    }
}
