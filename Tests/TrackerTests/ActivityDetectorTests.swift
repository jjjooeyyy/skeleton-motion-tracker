import Foundation
import XCTest
import SkeletonMotionTracker

final class ActivityDetectorTests: XCTestCase {
    private let full = Region(x: 0, y: 0, width: 1, height: 1)

    private struct LoadedClip {
        let samples: [(frame: Frame, lockID: UInt64?, suspectBends: Set<Joint>)]
        let suspectFrameCount: Int
    }

    private func fixturesDirectory() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // TrackerTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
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
            return LoadedClip(samples: [], suspectFrameCount: 0)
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
        return LoadedClip(samples: samples, suspectFrameCount: suspectByIndex.count)
    }

    func testAllSixRealFixturesMatchActivityJSInBatchAndStreaming() throws {
        struct CaseSpec {
            let file: String
            let fps: Double
            let kind: ActivityKind
            let landmark: Landmark
            let batchSides: Set<ActivitySide>
            let expectedSuspectFrames: Int
        }

        let cases: [CaseSpec] = [
            .init(file: "squat.json", fps: 25, kind: .squat, landmark: .knee, batchSides: [.left, .right], expectedSuspectFrames: 0),
            .init(file: "second.json", fps: 30, kind: .pushUp, landmark: .elbow, batchSides: [.right], expectedSuspectFrames: 0),
            .init(file: "third.json", fps: 30000.0 / 1001.0, kind: .jumpingJack, landmark: .shoulder, batchSides: [.left, .right], expectedSuspectFrames: 0),
            .init(file: "fourth.json", fps: 30000.0 / 1001.0, kind: .lunge, landmark: .knee, batchSides: [.left], expectedSuspectFrames: 0),
            .init(file: "fifth.json", fps: 30, kind: .shoulderPress, landmark: .elbow, batchSides: [.left, .right], expectedSuspectFrames: 0),
            .init(file: "sixth.json", fps: 30000.0 / 1001.0, kind: .bicepCurl, landmark: .elbow, batchSides: [.left, .right], expectedSuspectFrames: 7),
        ]

        for spec in cases {
            let loaded = try loadFixture(spec.file, fps: spec.fps)
            XCTAssertEqual(loaded.suspectFrameCount, spec.expectedSuspectFrames, spec.file)

            // Batch parity
            let batch = ActivityDetector.classify(loaded.samples)
            XCTAssertEqual(batch.kind, spec.kind, "batch kind \(spec.file)")
            XCTAssertEqual(batch.primaryLandmark, spec.landmark, "batch landmark \(spec.file)")
            XCTAssertEqual(batch.sides, spec.batchSides, "batch sides \(spec.file)")
            XCTAssertEqual(batch.windowFrames, loaded.samples.count)

            // Mirror & scale invariance
            let mirrored = loaded.samples.map { entry -> (frame: Frame, lockID: UInt64?, suspectBends: Set<Joint>) in
                var pts: [Joint: Sample] = [:]
                for joint in Joint.allCases where joint.rawValue < 12 {
                    if let s = entry.frame[joint] {
                        pts[joint] = Sample(x: 1.5 - s.x * 2.0, y: s.y * 2.0, confidence: s.confidence)
                    }
                }
                let f = Frame(width: entry.frame.width, height: entry.frame.height,
                              timestamp: entry.frame.timestamp, samples: pts)
                return (f, entry.lockID, entry.suspectBends)
            }
            XCTAssertEqual(ActivityDetector.classify(mirrored).kind, spec.kind, "mirror \(spec.file)")

            // Stillness must remain unknown
            let first = loaded.samples[0].frame
            let still = loaded.samples.map { entry -> (frame: Frame, lockID: UInt64?, suspectBends: Set<Joint>) in
                var pts: [Joint: Sample] = [:]
                for joint in Joint.allCases where joint.rawValue < 12 {
                    if let s = first[joint] { pts[joint] = s }
                }
                return (Frame(width: first.width, height: first.height,
                              timestamp: entry.frame.timestamp, samples: pts), 1, [])
            }
            XCTAssertEqual(ActivityDetector.classify(still).kind, .unknown, "still \(spec.file)")

            // Streaming sliding-window parity
            var detector = ActivityDetector()
            var detected = false
            var last = ActivityAssessment(kind: .unknown, primaryLandmark: nil, sides: [], windowFrames: 0)
            for (idx, sample) in loaded.samples.enumerated() {
                last = detector.update(frame: sample.frame, lockID: sample.lockID,
                                       suspectBends: sample.suspectBends, acquired: idx == 0)
                if last.kind == spec.kind { detected = true }
            }
            XCTAssertTrue(detected, "stream detected \(spec.file)")
            XCTAssertEqual(last.kind, spec.kind, "stream end kind \(spec.file)")
            XCTAssertEqual(last.primaryLandmark, spec.landmark, "stream end landmark \(spec.file)")
            XCTAssertFalse(last.activeJoints.isEmpty, "activeJoints \(spec.file)")
        }
    }

    func testSafetyRejectionsAndOcclusionHonesty() throws {
        let curl = try loadFixture("sixth.json", fps: 30000.0 / 1001.0).samples
        let press = try loadFixture("fifth.json", fps: 30).samples
        let lunge = try loadFixture("fourth.json", fps: 30000.0 / 1001.0).samples

        // Empty input
        XCTAssertEqual(ActivityDetector.classify([TrackingResult]()).kind, .unknown)
        XCTAssertEqual(ActivityDetector.classify([(frame: Frame, lockID: UInt64?, suspectBends: Set<Joint>)]()).kind, .unknown)

        // Close-up curl missing hips must remain unknown
        let noHips = curl.map { entry -> (frame: Frame, lockID: UInt64?, suspectBends: Set<Joint>) in
            var pts: [Joint: Sample] = [:]
            for joint in Joint.allCases where joint.rawValue < 12 && joint != .leftHip && joint != .rightHip {
                if let s = entry.frame[joint] { pts[joint] = s }
            }
            return (Frame(width: entry.frame.width, height: entry.frame.height,
                          timestamp: entry.frame.timestamp, samples: pts), 1, entry.suspectBends)
        }
        XCTAssertEqual(ActivityDetector.classify(noHips).kind, .unknown)

        // Marking all elbows suspect on curl rejects classification
        let allSuspectElbows = curl.map { ($0.frame, $0.lockID, Set([Joint.leftElbow, .rightElbow])) }
        XCTAssertEqual(ActivityDetector.classify(allSuspectElbows).kind, .unknown)

        // Marking active lunge knee suspect rejects classification
        let badLungeKnee = lunge.map { ($0.frame, $0.lockID, Set([Joint.leftKnee])) }
        XCTAssertEqual(ActivityDetector.classify(badLungeKnee).kind, .unknown)

        // Single real overhead lift without returning to rack must not classify as press
        XCTAssertEqual(ActivityDetector.classify(Array(press.prefix(90))).kind, .unknown)

        // Mixed two-activity batch must remain unknown
        let mixed = lunge + press.enumerated().map { idx, entry in
            var pts: [Joint: Sample] = [:]
            for joint in Joint.allCases where joint.rawValue < 12 {
                if let s = entry.frame[joint] { pts[joint] = s }
            }
            let t = 5.0 + Double(idx) / 30.0
            return (Frame(width: entry.frame.width, height: entry.frame.height, timestamp: t, samples: pts),
                    UInt64?(1), entry.suspectBends)
        }
        XCTAssertEqual(ActivityDetector.classify(mixed).kind, .unknown)
    }

    func testStreamingResetsOnSubjectTrackerDiscontinuities() throws {
        let pushUp = try loadFixture("second.json", fps: 30, width: 1280, height: 720).samples
        var tracker = SubjectTracker()
        var detector = ActivityDetector()
        var results: [TrackingResult] = []

        // Feed real push-up frames end-to-end through SubjectTracker -> ActivityDetector
        var lastAssessment = ActivityAssessment(kind: .unknown, primaryLandmark: nil, sides: [], windowFrames: 0)
        for sample in pushUp {
            let tracked = tracker.track([sample.frame], requiring: [.shoulder, .hip],
                                        crop: full, interior: full, at: sample.frame.timestamp)
            results.append(tracked)
            lastAssessment = detector.update(tracked, interior: full)
        }
        XCTAssertEqual(lastAssessment.kind, .pushUp)
        XCTAssertEqual(ActivityDetector.classify(results, interior: full).kind, .pushUp)

        // Gap > 150ms clears sliding window back to 1 frame -> unknown
        let gappedTime = (pushUp.last?.frame.timestamp ?? 1.0) + 0.25
        var gappedPts: [Joint: Sample] = [:]
        for joint in Joint.allCases where joint.rawValue < 12 {
            if let s = pushUp.last?.frame[joint] { gappedPts[joint] = s }
        }
        let gappedFrame = Frame(width: 1280, height: 720, timestamp: gappedTime, samples: gappedPts)
        let afterGap = detector.update(frame: gappedFrame, lockID: 1)
        XCTAssertEqual(afterGap.kind, .unknown)
        XCTAssertEqual(afterGap.windowFrames, 1)

        // Lock loss clears window completely
        let lost = tracker.track([], requiring: [.shoulder, .hip], crop: full, interior: full, at: gappedTime + 1.0)
        let afterLoss = detector.update(lost, interior: full)
        XCTAssertEqual(afterLoss.kind, .unknown)
        XCTAssertEqual(afterLoss.windowFrames, 0)

        // New lockID resets window
        for (i, sample) in pushUp.enumerated() {
            var pts: [Joint: Sample] = [:]
            for joint in Joint.allCases where joint.rawValue < 12 {
                if let s = sample.frame[joint] { pts[joint] = s }
            }
            let f = Frame(width: 1280, height: 720, timestamp: 10.0 + Double(i) / 30.0, samples: pts)
            lastAssessment = detector.update(frame: f, lockID: 2, acquired: i == 0)
        }
        XCTAssertEqual(lastAssessment.kind, .pushUp)

        let nextTime = 10.0 + Double(pushUp.count) / 30.0
        let newLockFrame = Frame(width: 1280, height: 720, timestamp: nextTime, samples: gappedPts)
        let afterLockChange = detector.update(frame: newLockFrame, lockID: 3)
        XCTAssertEqual(afterLockChange.kind, .unknown)
        XCTAssertEqual(afterLockChange.windowFrames, 1)

        // Dimension change resets window
        let resizedFrame = Frame(width: 640, height: 480, timestamp: nextTime + 1.0 / 30.0, samples: gappedPts)
        let afterResize = detector.update(frame: resizedFrame, lockID: 3)
        XCTAssertEqual(afterResize.kind, .unknown)
        XCTAssertEqual(afterResize.windowFrames, 1)
    }

    func testStreamingTransitionsCleanlyBetweenExercises() throws {
        let squat = try loadFixture("squat.json", fps: 25).samples
        let pushUp = try loadFixture("second.json", fps: 30).samples

        var detector = ActivityDetector()
        var sawSquat = false
        var sawTransitionUnknown = false
        var switchedToPushUp = false
        var last = ActivityAssessment(kind: .unknown, primaryLandmark: nil, sides: [], windowFrames: 0)

        for i in 0..<120 {
            var pts: [Joint: Sample] = [:]
            for joint in Joint.allCases where joint.rawValue < 12 {
                if let s = squat[i].frame[joint] { pts[joint] = s }
            }
            let f = Frame(width: 1920, height: 1080, timestamp: Double(i) / 30.0, samples: pts)
            last = detector.update(frame: f, lockID: 1, acquired: i == 0)
            if last.kind == .squat { sawSquat = true }
        }

        for i in 0..<160 {
            let src = pushUp[i % pushUp.count].frame
            var pts: [Joint: Sample] = [:]
            for joint in Joint.allCases where joint.rawValue < 12 {
                if let s = src[joint] { pts[joint] = s }
            }
            let f = Frame(width: 1920, height: 1080, timestamp: Double(120 + i) / 30.0, samples: pts)
            last = detector.update(frame: f, lockID: 1)
            if last.kind == .unknown { sawTransitionUnknown = true }
            if last.kind == .pushUp { switchedToPushUp = true }
        }

        XCTAssertTrue(sawSquat)
        XCTAssertTrue(sawTransitionUnknown)
        XCTAssertTrue(switchedToPushUp)
        XCTAssertEqual(last.kind, .pushUp)
    }
}
