import Foundation
import SkeletonMotionTracker

struct QualityBench {
    private let tcn: WristTCN?
    private let exercise: PoseQualityAnalyzer.Exercise?
    init(temporalWrist: Bool = false, tcn: WristTCN? = nil, exercise: PoseQualityAnalyzer.Exercise? = nil) {
        self.exercise = exercise
        totals.exercise = exercise?.rawValue
        self.tcn = tcn
        totals.coreML = tcn != nil
        totals.temporalWrist = temporalWrist
    }

    struct Totals: Codable {
        var exercise: String?
        var coreML = false
        var temporalWrist = false
        var modelTicks = 0, modelPairs = 0, modelRecovered = 0
        var videos = 0, ticks = 0, present = 0, correct = 0, wrong = 0, missed = 0
        var multiple = 0, correctMultiple = 0, unexpected = 0, switchesAway = 0
        var longestWrongRun = 0, wrongRuns = 0
        var seedFailures = 0, originalLockWrong = 0, originalLockUnexpected = 0
        var originalLockPresent = 0, originalLockCorrect = 0, recovered = 0
        var gaps = 0, predictions = 0, accurate = 0, resumed = 0
        var correctedPairs = 0, delayedRecovered = 0
        var crossingLabels = 0, crossingTicks = 0, crossingCorrect = 0, crossingWrong = 0
        var observedGaps = 0, identityRetained = 0, measuredReturns = 0
        var latencyP95Ms = 0.0
        var jitterReduction = 0.0
    }

    private static let full = Region(x: 0, y: 0, width: 1, height: 1)
    private static let required: [Landmark] = [.shoulder, .hip, .knee]
    private var totals = Totals()
    private var times = [Double]()

    // Evaluate in a second stream. Hidden wrists cannot affect the unmodified benchmark.
    private struct Gap {
        let wrist: Joint
        let start: Int
        var modelTicks = 0
        var onTarget = true
        var predicted = true
        var accurate = true
    }

    private static func frame(_ f: FixtureFrame, hiding: Joint? = nil) throws -> Frame {
        var samples = [Joint: Sample]()
        for j in f.joints {
            guard let joint = Joint(rawValue: UInt32(j.id)), samples[joint] == nil,
                  j.x.isFinite, j.y.isFinite else { throw FixtureError("invalid quality joint") }
            samples[joint] = Sample(x: j.x, y: j.y, confidence: j.confidence)
        }
        if let hiding { samples[hiding] = nil }
        return Frame(width: f.width, height: f.height, timestamp: f.timestamp, samples: samples)
    }

    // Require two prior observations, two hidden and one return observation,
    // with consecutive frames throughout. Choose the side before looking at output.
    private static func candidate(_ ticks: [FixtureTick], _ i: Int) -> Gap? {
        guard i >= 2, i + 2 < ticks.count else { return nil }
        let window = ticks[(i-2)...(i+2)]
        guard window.allSatisfy({ $0.expectedIndex >= 0 }),
              window.last!.now - window.first!.now <= 0.14 else { return nil }
        for wrist in [Joint.leftWrist, .rightWrist] {
            let base = wrist == .leftWrist ? 0 : 6
            if window.allSatisfy({ tick in
                let points = tick.frames[tick.expectedIndex].joints
                return [base, base+2, base+3].allSatisfy { id in
                    points.contains { $0.id == id && $0.confidence >= 0.7 }
                }
            }) { return Gap(wrist: wrist, start: i) }
        }
        return nil
    }

    // Naturally missing annotations have no hidden point to compare against.
    // Score identity continuity and the first measured return separately.
    private struct LastSeen {
        let index: Int
        let lock: UInt64?
        let clean: Bool
    }

    mutating func add(_ ticks: [FixtureTick], crossings: Set<Int>? = nil) throws {
        guard ticks.count >= 2, ticks[0].expectedIndex == 0, ticks[0].frames.count == 1,
              ticks.allSatisfy({ $0.now.isFinite && $0.expectedIndex >= -1 && $0.expectedIndex < $0.frames.count }),
              zip(ticks, ticks.dropFirst()).allSatisfy({ $0.now < $1.now }) else {
            throw FixtureError("quality needs ordered labeled ticks with a single target seed")
        }
        if let crossings {
            guard crossings.allSatisfy({ $0 > 0 && $0 < ticks.count && ticks[$0].expectedIndex >= 0
                                        && ticks[$0].frames.count > 1 }) else {
                throw FixtureError("invalid crossing labels")
            }
            totals.crossingLabels += 1
        }
        var seen = [Joint: LastSeen]()
        var wrongRun = 0
        var lastWrong = -1
        totals.videos += 1
        var tracker = SubjectTracker(), masked = SubjectTracker()
        var analyzer = PoseQualityAnalyzer(temporalWrist: totals.temporalWrist, tcn: tcn, exercise: exercise)
        var recovery = PoseQualityAnalyzer(temporalWrist: totals.temporalWrist, tcn: tcn, exercise: exercise)
        var gap: Gap?
        var lastCorrect = false
        var seedID: UInt64?
        for (i, tick) in ticks.enumerated() {
            let frames = try tick.frames.map { try Self.frame($0) }
            let start = DispatchTime.now().uptimeNanoseconds
            let result = tracker.track(frames, requiring: Self.required, crop: Self.full,
                                       interior: Self.full, at: tick.now)
            let report = analyzer.update(result, interior: Self.full)
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            withExtendedLifetime(report) {}
            let expected = tick.expectedIndex
            let correct = expected >= 0 && expected == result.detectionIndex
            if i == 0 {
                seedID = result.lockID
                if !correct { totals.seedFailures += 1 }
            } else {
                let original = seedID != nil && result.lockID == seedID
                if original && expected >= 0 {
                    totals.originalLockPresent += 1
                    if correct { totals.originalLockCorrect += 1 }
                    else if result.detectionIndex != nil { totals.originalLockWrong += 1 }
                } else if original && result.detectionIndex != nil {
                    totals.originalLockUnexpected += 1
                }
                times.append(Double(elapsed) / 1e6)
                totals.ticks += 1
                if expected >= 0 && !correct && result.detectionIndex != nil {
                    if wrongRun == 0 { totals.wrongRuns += 1 }
                    wrongRun += 1
                    totals.longestWrongRun = max(totals.longestWrongRun, wrongRun)
                } else {
                    wrongRun = 0
                }
                if expected >= 0 {
                    totals.present += 1
                    if frames.count > 1 {
                        totals.multiple += 1
                        if correct { totals.correctMultiple += 1 }
                    }
                    if correct { totals.correct += 1 }
                    else if result.detectionIndex == nil { totals.missed += 1 }
                    else {
                        totals.wrong += 1
                        if lastCorrect { totals.switchesAway += 1 }
                    }
                } else if result.detectionIndex != nil { totals.unexpected += 1 }
            }
            if crossings?.contains(i) == true {
                totals.crossingTicks += 1
                if correct { totals.crossingCorrect += 1 }
                else if result.detectionIndex != nil { totals.crossingWrong += 1 }
            }
            if !correct && result.detectionIndex != nil { lastWrong = i }
            if expected < 0 {
                seen.removeAll()
            } else {
                for raw in ticks[i].frames[expected].joints where raw.id < 12 && raw.confidence >= 0.3 {
                    guard let joint = Joint(rawValue: UInt32(raw.id)) else { continue }
                    let mappedID = result.swapped ? (raw.id + 6) % 12 : raw.id
                    guard let mapped = Joint(rawValue: UInt32(mappedID)) else { continue }
                    let clean = correct && (report.joints[mapped]?.score ?? 0) > 0
                    if let prior = seen[joint], i > prior.index + 1,
                       tick.now - ticks[prior.index].now <= 0.5 {
                        totals.observedGaps += 1
                        if prior.lock != nil, prior.lock == result.lockID, lastWrong < prior.index, correct {
                            totals.identityRetained += 1
                            if prior.clean && clean { totals.measuredReturns += 1 }
                        }
                    }
                    seen[joint] = LastSeen(index: i, lock: correct ? result.lockID : nil, clean: clean)
                }
            }
            lastCorrect = correct

            if i % 10 == 5 { gap = Self.candidate(ticks, i) }
            var inputs = frames
            if let g = gap, i < g.start + 2 {
                inputs[expected] = try Self.frame(tick.frames[expected], hiding: g.wrist)
            }
            let match = masked.track(inputs, requiring: Self.required, crop: Self.full,
                                     interior: Self.full, at: tick.now)
            let quality = recovery.update(match, interior: Self.full)
            guard var g = gap else { continue }
            if i == g.start + 2 {
                totals.gaps += 1
                totals.modelTicks += g.modelTicks
                if g.modelTicks == 2 { totals.modelPairs += 1 }
                if g.predicted { totals.predictions += 1 }
                if g.accurate { totals.accurate += 1 }
                if match.detectionIndex == expected, case .smoothed = quality.display[g.wrist] {
                    totals.resumed += 1
                    if g.accurate {
                        totals.recovered += 1
                        if g.modelTicks == 2 { totals.modelRecovered += 1 }
                    }
                    // Score return-time corrections separately. Both masked
                    // ticks must still select the target.
                    if g.onTarget, let points = quality.wristCorrections[g.wrist], points.count == 2 {
                        totals.correctedPairs += 1
                        var valid = true
                        for (offset, p) in points.enumerated() {
                            let source = ticks[g.start + offset]
                            let original = try Self.frame(source.frames[source.expectedIndex])
                            if p.timestamp != original.timestamp ||
                                !Self.close(p.x, p.y, to: g.wrist, in: original) { valid = false }
                        }
                        if valid { totals.delayedRecovered += 1 }
                    }
                }
                gap = nil
                continue
            }
            if match.detectionIndex != expected { g.onTarget = false }
            if quality.temporalPredictions.contains(g.wrist) { g.modelTicks += 1 }
            let truth = frames[expected]
            if match.detectionIndex == expected,
               case let .predicted(x, y, _) = quality.display[g.wrist] {
                if !Self.close(x, y, to: g.wrist, in: truth) { g.accurate = false }
            } else {
                g.predicted = false
                g.accurate = false
            }
            gap = g
        }
    }

    private static func close(_ x: Double, _ y: Double, to joint: Joint, in truth: Frame) -> Bool {
        let left = joint == .leftWrist
        guard let wrist = truth[joint], let shoulder = truth[left ? .leftShoulder : .rightShoulder],
              let hip = truth[left ? .leftHip : .rightHip] else { return false }
        let aspect = truth.width / truth.height
        let torso = hypot((shoulder.x - hip.x) * aspect, shoulder.y - hip.y)
        return torso > 0 && hypot((x - wrist.x) * aspect, y - wrist.y) <= 0.1 * torso
    }

    static func jitter() throws -> Double {
        var raw = 0.0, drawn = 0.0
        for fps in [24, 30, 60] {
            var tracker = SubjectTracker(), analyzer = PoseQualityAnalyzer()
            var rng: UInt64 = 42
            for i in 0..<(fps * 10) {
                rng = rng &* 6364136223846793005 &+ 1
                let noise = (Double(rng >> 32) / Double(UInt32.max) - 0.5) * 0.02
                let t = Double(i) / Double(fps)
                let frame = Frame(width: 640, height: 480, timestamp: t, samples: [
                    .leftShoulder: Sample(x: 0.3, y: 0.2, confidence: 0.9),
                    .leftHip: Sample(x: 0.3, y: 0.6, confidence: 0.9),
                    .leftKnee: Sample(x: 0.3, y: 0.8, confidence: 0.9),
                    .leftWrist: Sample(x: 0.5 + noise, y: 0.4, confidence: 0.9)])
                let result = tracker.track([frame], requiring: required, crop: full, interior: full, at: t)
                guard case let .smoothed(point) = analyzer.update(result, interior: full).display[.leftWrist]
                else { throw FixtureError("missing jitter output") }
                if i >= fps { raw += abs(noise); drawn += abs(point.x - 0.5) }
            }
        }
        return 1 - drawn / raw
    }

    func summary() throws -> Totals {
        guard !times.isEmpty else { throw FixtureError("no scored ticks") }
        var output = totals
        output.latencyP95Ms = times.sorted()[Int(ceil(Double(times.count) * 0.95)) - 1]
        output.jitterReduction = try Self.jitter()
        return output
    }
}
