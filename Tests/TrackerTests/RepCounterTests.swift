import Foundation
import XCTest
import SkeletonMotionTracker

final class RepCounterTests: XCTestCase {
    private let full = Region(x: 0, y: 0, width: 1, height: 1)

    private struct LoadedClip {
        let samples: [(frame: Frame, lockID: UInt64?, suspectBends: Set<Joint>)]
        let suspectByIndex: [Int: Set<Joint>]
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
            return LoadedClip(samples: [], suspectByIndex: [:])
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
        return LoadedClip(samples: samples, suspectByIndex: suspectByIndex)
    }

    private func makeElbowFrame(timestamp: Double, leftDeg: Double, rightDeg: Double,
                                width: Double = 1000, height: Double = 1000) -> Frame {
        var map: [Joint: Sample] = [:]
        func addArm(shoulder: Joint, elbow: Joint, wrist: Joint, hip: Joint, sx: Double, deg: Double) {
            let sy = 0.30, ex = sx, ey = 0.50
            let rad = deg * .pi / 180.0
            let wx = ex + 0.18 * sin(rad)
            let wy = ey - 0.18 * cos(rad)
            map[shoulder] = Sample(x: sx, y: sy, confidence: 0.95)
            map[elbow] = Sample(x: ex, y: ey, confidence: 0.95)
            map[wrist] = Sample(x: wx, y: wy, confidence: 0.95)
            map[hip] = Sample(x: sx, y: 0.70, confidence: 0.95)
        }
        addArm(shoulder: .leftShoulder, elbow: .leftElbow, wrist: .leftWrist, hip: .leftHip, sx: 0.40, deg: leftDeg)
        addArm(shoulder: .rightShoulder, elbow: .rightElbow, wrist: .rightWrist, hip: .rightHip, sx: 0.60, deg: rightDeg)
        return Frame(width: width, height: height, timestamp: timestamp, samples: map)
    }

    func testAllSixRealFixtures() throws {
        // 1. Squat -> 1 rep
        let squat = try loadFixture("squat.json", fps: 25)
        var squatCounter = RepCounter(activity: .squat)
        var squatLast: RepUpdate?
        for (i, s) in squat.samples.enumerated() {
            squatLast = squatCounter.update(frame: s.frame, lockID: s.lockID, suspectBends: s.suspectBends, acquired: i == 0)
        }
        XCTAssertEqual(squatLast?.reps, 1)
        XCTAssertEqual(squatLast?.phase, .ready)
        XCTAssertNotNil(squatLast?.lastRepDurationSec)

        // 2. Push-up (second.json: single pass ends at peak 0 reps; looped 2x -> 1 rep)
        let push = try loadFixture("second.json", fps: 30)
        var pushCounter = RepCounter(activity: .pushUp)
        var pushLast: RepUpdate?
        for (i, s) in push.samples.enumerated() {
            pushLast = pushCounter.update(frame: s.frame, lockID: s.lockID, suspectBends: s.suspectBends, acquired: i == 0)
        }
        XCTAssertEqual(pushLast?.reps, 0)
        XCTAssertEqual(pushLast?.phase, .peak)
        for (i, s) in push.samples.enumerated() {
            let shifted = Frame(width: s.frame.width, height: s.frame.height,
                                timestamp: Double(push.samples.count + i) / 30.0,
                                samples: Dictionary(uniqueKeysWithValues: Joint.allCases.compactMap { j in
                                    s.frame[j].map { (j, $0) }
                                }))
            pushLast = pushCounter.update(frame: shifted, lockID: s.lockID, suspectBends: s.suspectBends)
        }
        XCTAssertEqual(pushLast?.reps, 1)

        // 3. Jumping Jack -> 1 rep
        let jack = try loadFixture("third.json", fps: 30000.0 / 1001.0)
        var jackCounter = RepCounter(activity: .jumpingJack)
        var jackLast: RepUpdate?
        for (i, s) in jack.samples.enumerated() {
            jackLast = jackCounter.update(frame: s.frame, lockID: s.lockID, suspectBends: s.suspectBends, acquired: i == 0)
        }
        XCTAssertEqual(jackLast?.reps, 1)
        XCTAssertEqual(jackLast?.phase, .ready)

        // 4. Lunge -> 1 rep
        let lunge = try loadFixture("fourth.json", fps: 30000.0 / 1001.0)
        var lungeCounter = RepCounter(activity: .lunge)
        var lungeLast: RepUpdate?
        for (i, s) in lunge.samples.enumerated() {
            lungeLast = lungeCounter.update(frame: s.frame, lockID: s.lockID, suspectBends: s.suspectBends, acquired: i == 0)
        }
        XCTAssertEqual(lungeLast?.reps, 1)
        XCTAssertEqual(lungeLast?.phase, .ready)

        // 5. Shoulder Press -> 1 rep
        let press = try loadFixture("fifth.json", fps: 30)
        var pressCounter = RepCounter(activity: .shoulderPress)
        var pressLast: RepUpdate?
        for (i, s) in press.samples.enumerated() {
            pressLast = pressCounter.update(frame: s.frame, lockID: s.lockID, suspectBends: s.suspectBends, acquired: i == 0)
        }
        XCTAssertEqual(pressLast?.reps, 1)
        XCTAssertEqual(pressLast?.phase, .ready)

        // 6. Bicep Curl (sixth.json: 7 real suspectBends frames f66-70, 72-73; half-cycle extended->curled)
        let curlFps = 30000.0 / 1001.0
        let curl = try loadFixture("sixth.json", fps: curlFps)
        XCTAssertEqual(curl.suspectByIndex.count, 7)

        var curlCounter = RepCounter(activity: .bicepCurl)
        var curlLast: RepUpdate?
        for (i, s) in curl.samples.enumerated() {
            let update = curlCounter.update(frame: s.frame, lockID: s.lockID, suspectBends: s.suspectBends, acquired: i == 0)
            curlLast = update
            if (67...69).contains(i) {
                XCTAssertTrue(update.isOccluded, "frame \(i) both elbows suspect -> full occlusion")
                XCTAssertNil(update.activeAngleDeg, "frame \(i) angle must be nil")
                XCTAssertEqual(update.occludedSides, [.left, .right])
            } else if i == 66 || i == 70 {
                XCTAssertFalse(update.isOccluded)
                XCTAssertEqual(update.activeSides, [.right])
                XCTAssertEqual(update.occludedSides, [.left])
            } else if i == 72 || i == 73 {
                XCTAssertFalse(update.isOccluded)
                XCTAssertEqual(update.activeSides, [.left])
                XCTAssertEqual(update.occludedSides, [.right])
            }
        }
        XCTAssertEqual(curlLast?.reps, 0)
        XCTAssertEqual(curlLast?.phase, .peak)

        // Single-side verification across all 7 suspect frames
        var leftCurl = RepCounter(activity: .bicepCurl, allowedSides: [.left])
        var rightCurl = RepCounter(activity: .bicepCurl, allowedSides: [.right])
        for (i, s) in curl.samples.enumerated() {
            let lu = leftCurl.update(frame: s.frame, lockID: s.lockID, suspectBends: s.suspectBends, acquired: i == 0)
            let ru = rightCurl.update(frame: s.frame, lockID: s.lockID, suspectBends: s.suspectBends, acquired: i == 0)
            if (66...70).contains(i) {
                XCTAssertTrue(lu.isOccluded)
                XCTAssertNil(lu.activeAngleDeg)
            }
            if (67...69).contains(i) || i == 72 || i == 73 {
                XCTAssertTrue(ru.isOccluded)
                XCTAssertNil(ru.activeAngleDeg)
            }
        }
    }

    func testAdversarialOcclusionAndAntiGhostRepProtection() throws {
        // 1. Fake 160 -> 35 -> 160 cycle flagged in suspectBends -> 0 ghost reps
        var counter = RepCounter(activity: .bicepCurl)
        for i in 0..<60 {
            let isFakeDip = (15..<35).contains(i)
            let deg = isFakeDip ? 35.0 : 165.0
            let sus: Set<Joint> = isFakeDip ? [.leftElbow, .rightElbow] : []
            let frame = makeElbowFrame(timestamp: Double(i) / 30.0, leftDeg: deg, rightDeg: deg)
            let update = counter.update(frame: frame, lockID: 1, suspectBends: sus, acquired: i == 0)
            if isFakeDip {
                XCTAssertTrue(update.isOccluded)
                XCTAssertNil(update.activeAngleDeg)
            }
        }
        XCTAssertEqual(counter.reps, 0)

        // 2. Single-frame jitter spikes without suspectBends -> 0 ghost reps
        counter.reset()
        for i in 0..<50 {
            let deg = (i == 12 || i == 25 || i == 26) ? 30.0 : 165.0
            let frame = makeElbowFrame(timestamp: Double(i) / 30.0, leftDeg: deg, rightDeg: deg)
            _ = counter.update(frame: frame, lockID: 1, acquired: i == 0)
        }
        XCTAssertEqual(counter.reps, 0)

        // 3. Push-up with left arm permanently occluded -> right arm still counts 1 rep
        let push = try loadFixture("second.json", fps: 30)
        var pushCounter = RepCounter(activity: .pushUp)
        var lastPush: RepUpdate?
        for loop in 0..<2 {
            for (i, s) in push.samples.enumerated() {
                let shifted = Frame(width: s.frame.width, height: s.frame.height,
                                    timestamp: Double(loop * push.samples.count + i) / 30.0,
                                    samples: Dictionary(uniqueKeysWithValues: Joint.allCases.compactMap { j in
                                        s.frame[j].map { (j, $0) }
                                    }))
                let update = pushCounter.update(frame: shifted, lockID: 1,
                                                suspectBends: [.leftElbow],
                                                acquired: loop == 0 && i == 0)
                XCTAssertFalse(update.isOccluded)
                XCTAssertEqual(update.activeSides, [.right])
                XCTAssertEqual(update.occludedSides, [.left])
                lastPush = update
            }
        }
        XCTAssertEqual(lastPush?.reps, 1)

        // 4. Brief 300ms full occlusion mid-rep holds phase and completes 1 rep cleanly
        var holdCounter = RepCounter(activity: .bicepCurl)
        for i in 0..<55 {
            let deg: Double
            let sus: Set<Joint>
            if (10..<20).contains(i) {
                deg = 45.0; sus = []
            } else if (20..<29).contains(i) {
                deg = 165.0; sus = [.leftElbow, .rightElbow]
            } else if (29..<34).contains(i) {
                deg = 55.0; sus = []
            } else {
                deg = 165.0; sus = []
            }
            let frame = makeElbowFrame(timestamp: Double(i) / 30.0, leftDeg: deg, rightDeg: deg)
            let u = holdCounter.update(frame: frame, lockID: 1, suspectBends: sus, acquired: i == 0)
            if (20..<29).contains(i) {
                XCTAssertTrue(u.isOccluded)
                XCTAssertNil(u.activeAngleDeg)
                XCTAssertEqual(u.phase, .peak)
            }
        }
        XCTAssertEqual(holdCounter.reps, 1)

        // 5. Prolonged >500ms occlusion aborts partial rep -> 0 ghost reps
        var timeoutCounter = RepCounter(activity: .bicepCurl)
        var sawAbort = false
        for i in 0..<65 {
            let deg: Double = (10..<20).contains(i) ? 45.0 : 165.0
            let sus: Set<Joint> = (20..<42).contains(i) ? [.leftElbow, .rightElbow] : []
            let frame = makeElbowFrame(timestamp: Double(i) / 30.0, leftDeg: deg, rightDeg: deg)
            let u = timeoutCounter.update(frame: frame, lockID: 1, suspectBends: sus, acquired: i == 0)
            if i == 41 && u.isOccluded && u.phase == .unknown { sawAbort = true }
        }
        XCTAssertTrue(sawAbort)
        XCTAssertEqual(timeoutCounter.reps, 0)
    }

    func testEndToEndSubjectTrackerActivityDetectorRepCounterPipeline() throws {
        // Feed real squat.json through SubjectTracker -> ActivityDetector -> RepCounter.
        // Loop squat twice so ActivityDetector locks onto .squat on cycle 1 and RepCounter counts cycle 2 cleanly.
        let clip = try loadFixture("squat.json", fps: 25)
        let required: [Landmark] = [.shoulder, .hip, .knee, .ankle]
        var tracker = SubjectTracker()
        var detector = ActivityDetector()
        var counter = RepCounter()
        var detectedSquat = false
        var finalUpdate: RepUpdate?

        for loop in 0..<2 {
            for (i, s) in clip.samples.enumerated() {
                let ts = Double(loop * clip.samples.count + i) / 25.0
                let shifted = Frame(width: s.frame.width, height: s.frame.height, timestamp: ts,
                                    samples: Dictionary(uniqueKeysWithValues: Joint.allCases.compactMap { j in
                                        s.frame[j].map { (j, $0) }
                                    }))
                let tracked = tracker.track([shifted], requiring: required, crop: full, interior: full, at: ts)
                let activity = detector.update(tracked, interior: full)
                if activity.kind == .squat { detectedSquat = true }
                finalUpdate = counter.update(tracked, interior: full, activity: activity.kind)
            }
        }

        XCTAssertTrue(detectedSquat, "ActivityDetector should identify squat end-to-end")
        XCTAssertEqual(counter.activity, .squat)
        XCTAssertGreaterThanOrEqual(finalUpdate?.reps ?? 0, 1, "RepCounter should count at least 1 squat rep after activity locks")

        // Verify lock loss aborts partial rep while preserving reps, and explicit reset zeroes reps.
        let savedReps = counter.reps
        let miss = tracker.track([], requiring: required, crop: full, interior: full, at: 20.0)
        let afterMiss = counter.update(miss, interior: full)
        XCTAssertEqual(afterMiss.phase, .unknown)
        XCTAssertEqual(afterMiss.reps, savedReps)

        counter.reset()
        XCTAssertEqual(counter.reps, 0)
    }

    private func motionRulesDirectory() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // TrackerTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("Examples/MotionRules", isDirectory: true)
    }

    private func makeTripletFrame(timestamp: Double,
                                  left: JointTriplet, leftDeg: Double,
                                  right: JointTriplet, rightDeg: Double) -> Frame {
        var map: [Joint: Sample] = [:]
        func add(_ t: JointTriplet, bx: Double, deg: Double) {
            let by = 0.50
            let rad = deg * .pi / 180.0
            map[t.a] = Sample(x: bx, y: by - 0.20, confidence: 0.95)
            map[t.vertex] = Sample(x: bx, y: by, confidence: 0.95)
            map[t.c] = Sample(x: bx + 0.20 * sin(rad), y: by - 0.20 * cos(rad), confidence: 0.95)
        }
        add(left, bx: 0.35, deg: leftDeg)
        add(right, bx: 0.65, deg: rightDeg)
        return Frame(width: 1000, height: 1000, timestamp: timestamp, samples: map)
    }

    func testCustomRuleJSONDecodingValidationAndOcclusionSafety() throws {
        // 1. Decode all 4 shipped JSON rules and verify equality with static presets + Codable round-trip.
        let ruleFiles: [(String, CustomRepRule, Double, Double, Set<Joint>)] = [
            ("pull_up.json", .pullUp, 165.0, 55.0, [.leftElbow, .rightElbow]),
            ("deadlift.json", .deadlift, 95.0, 175.0, [.leftKnee, .rightKnee]),
            ("lateral_raise.json", .lateralRaise, 15.0, 90.0, [.leftElbow, .rightElbow]),
            ("sit_up.json", .sitUp, 150.0, 65.0, [.leftKnee, .rightKnee]),
        ]

        for (filename, expectedPreset, readyDeg, peakDeg, suspectSet) in ruleFiles {
            let data = try Data(contentsOf: motionRulesDirectory().appendingPathComponent(filename))
            let decoded = try CustomRepRule.fromJSON(data)
            XCTAssertEqual(decoded, expectedPreset, "JSON preset mismatch for \(filename)")
            let reencoded = try JSONEncoder().encode(decoded)
            let roundTripped = try CustomRepRule.fromJSON(reencoded)
            XCTAssertEqual(roundTripped, decoded, "Codable round-trip mismatch for \(filename)")

            guard let left = decoded.leftTriplet, let right = decoded.rightTriplet else {
                XCTFail("Expected bilateral triplets in \(filename)")
                continue
            }

            // Clean cycle -> 1 rep
            var counter = try RepCounter(customRule: decoded)
            XCTAssertTrue(counter.isUsingCustomRule)
            var last: RepUpdate?
            for i in 0..<45 {
                let deg: Double
                if (10..<15).contains(i) {
                    deg = readyDeg + (Double(i - 9) / 6.0) * (peakDeg - readyDeg)
                } else if (15..<25).contains(i) {
                    deg = peakDeg
                } else if (25..<30).contains(i) {
                    deg = peakDeg + (Double(i - 24) / 6.0) * (readyDeg - peakDeg)
                } else {
                    deg = readyDeg
                }
                let frame = makeTripletFrame(timestamp: Double(i) / 30.0,
                                             left: left, leftDeg: deg,
                                             right: right, rightDeg: deg)
                last = counter.update(frame: frame, lockID: 1, acquired: i == 0)
            }
            XCTAssertEqual(last?.reps, 1, "\(filename) clean cycle should count 1 rep")
            XCTAssertEqual(last?.phase, .ready)

            // Reset preserves custom rule while zeroing reps
            counter.reset()
            XCTAssertEqual(counter.reps, 0)
            XCTAssertTrue(counter.isUsingCustomRule)

            // Adversarial suspectBends -> 0 ghost reps
            var sawOccluded = false
            for i in 0..<45 {
                let fakePeak = (12..<26).contains(i)
                let deg = fakePeak ? peakDeg : readyDeg
                let sus: Set<Joint> = fakePeak ? suspectSet : []
                let frame = makeTripletFrame(timestamp: Double(i) / 30.0,
                                             left: left, leftDeg: deg,
                                             right: right, rightDeg: deg)
                let u = counter.update(frame: frame, lockID: 1, suspectBends: sus, acquired: i == 0)
                if fakePeak && u.isOccluded && u.activeAngleDeg == nil { sawOccluded = true }
            }
            XCTAssertEqual(counter.reps, 0, "\(filename) suspectBends must yield 0 ghost reps")
            XCTAssertTrue(sawOccluded)
        }

        // 2. Invalid rules throw CustomRepRuleError.invalidRule.
        let badRule = CustomRepRule(
            leftTriplet: JointTriplet(.leftShoulder, .leftElbow, .leftWrist),
            inverted: false,
            readyAngleDeg: 70.0,
            peakAngleDeg: 150.0
        )
        XCTAssertFalse(badRule.validate())
        XCTAssertThrowsError(try RepCounter(customRule: badRule)) { err in
            XCTAssertEqual(err as? CustomRepRuleError, .invalidRule)
        }

        // 3. Built-in preset(for: .squat) matches real squat.json (1 rep).
        let squatPreset = try XCTUnwrap(CustomRepRule.preset(for: .squat))
        var presetCounter = try RepCounter(customRule: squatPreset)
        let squat = try loadFixture("squat.json", fps: 25)
        var lastSquat: RepUpdate?
        for (i, s) in squat.samples.enumerated() {
            lastSquat = presetCounter.update(frame: s.frame, lockID: s.lockID, suspectBends: s.suspectBends, acquired: i == 0)
        }
        XCTAssertEqual(lastSquat?.reps, 1)
    }
}
