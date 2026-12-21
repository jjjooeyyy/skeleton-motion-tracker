import Foundation
import SkeletonMotionTracker

/// Manual image-space labels are used for scoring and to choose which
/// detection to mask. Tracker inputs contain only the original detector data.
struct ReviewedBench {
    struct Labels: Decodable {
        let width: Double
        let height: Double
        let windows: [Window]
        var selection: Selection? = nil
    }

    struct Selection: Decodable {
        let tick: Int
        let x: Double
        let y: Double
    }

    struct Window: Decodable {
        let start: Int
        let side: String
        let samples: [[Double]]
    }

    struct Report: Encodable {
        var imagePredictedTicks = 0
        var labeledTicks = 0
        var matchedTargets = 0
        var correctIdentity = 0
        var wrongIdentity = 0
        var withheld = 0
        var unresolvedSelected = 0
        var recovered = 0
        var torsoSideRealignments = 0
        var trackerSideSwaps = 0
        var windows = [WindowResult]()
        var diagnostics = [TickDiagnostic]()
        var tapAcquired = false
        var tapDelayFrames: Int?
        var weakHipAgreement = [Int]()
    }

    struct TickDiagnostic: Encodable {
        let tick: Int
        let detections: Int
        let targetMatched: Bool
        let reason: String
        let selectedIndex: Int?
        let correct: Bool
    }

    struct WindowResult: Encodable {
        let start: Int
        let errorsInTorsoLengths: [Double?]
        let detectorErrorsInTorsoLengths: [Double?]
        let measuredReturn: Bool
        var recovered: Bool { measuredReturn && errorsInTorsoLengths.allSatisfy { ($0 ?? .infinity) <= 0.1 } }
    }

    private static let region = Region(x: 0, y: 0, width: 1, height: 1)
    private static let required: [Landmark] = [.shoulder, .hip, .knee]

    static func run(_ ticks: [FixtureTick], labels: Labels, exercise: PoseQualityAnalyzer.Exercise,
                    model: WristTCN?, alignSides: Bool = false, motionAcquisition: Bool = false, manual: Bool = false, previewTap: Bool = false, luminance: Data? = nil) throws -> Report {
        guard labels.width.isFinite, labels.height.isFinite, labels.width > 0, labels.height > 0,
              !labels.windows.isEmpty, ticks.allSatisfy({ $0.now.isFinite }),
              zip(ticks, ticks.dropFirst()).allSatisfy({ $0.now < $1.now }) else {
            throw FixtureError("invalid reviewed input")
        }
        var frameBytes = 0, rowBytes = 0
        if let luminance {
            let first = ticks.lazy.compactMap { $0.frames.first }.first
            let w = first?.width ?? labels.width, h = first?.height ?? labels.height
            guard let width = Int(exactly: w), let height = Int(exactly: h),
                  width > 0, height > 0, abs(w - labels.width) <= 2, abs(h - labels.height) <= 2,
                  width <= 16384, height <= 16384, !ticks.isEmpty,
                  luminance.count / ticks.count == width * height, luminance.count % ticks.count == 0,
                  ticks.allSatisfy({ $0.frames.allSatisfy { $0.width == w && $0.height == h } })
            else { throw FixtureError("luma must contain one packed gray8 frame per fixture tick") }
            frameBytes = width * height
            rowBytes = width
        }
        let windows = labels.windows.sorted { $0.start < $1.start }
        var lastEnd = -1
        for window in windows {
            guard window.start > max(0, lastEnd), window.start <= ticks.count - 3,
                  ["left", "right"].contains(window.side), window.samples.count == 3,
                  window.samples.allSatisfy({ row in
                      row.count == 6 && row.enumerated().allSatisfy { i, value in
                          value.isFinite && value >= 0 && value <= (i.isMultiple(of: 2) ? labels.width : labels.height)
                      } && hypot(row[2] - row[4], row[3] - row[5]) >= 1
                  }), ticks[window.start+2].now - ticks[window.start-1].now <= 0.14 else {
                throw FixtureError("invalid or overlapping reviewed window at \(window.start)")
            }
            lastEnd = window.start + 2
        }

        if manual {
            guard let tap = labels.selection, tap.tick >= 0, tap.tick < windows[0].start,
                  tap.x.isFinite, tap.y.isFinite, (0...labels.width).contains(tap.x),
                  (0...labels.height).contains(tap.y) else {
                throw FixtureError("manual mode needs a valid tap before the first scored window")
            }
        }
        var tracker = SubjectTracker(acquisitionExercise: motionAcquisition ? exercise : nil)
        var masked = SubjectTracker(acquisitionExercise: motionAcquisition ? exercise : nil)
        var analyzer = PoseQualityAnalyzer(tcn: model, exercise: exercise)
        var report = Report()
        var windowIndex = 0
        var errors: [Double?] = []
        var detectorErrors: [Double?] = []

        let tap = manual ? labels.selection : nil
        func match(_ tracker: inout SubjectTracker, frames: [Frame], tick: FixtureTick,
                   index: Int, active: inout Bool, gesture: inout SubjectTap?) -> TrackingResult {
            if let tap {
                if previewTap && index < tap.tick {
                    // Mirror the live camera preview. Never count pre-tap frames.
                    return tracker.track(frames, requiring: required, crop: region, interior: region, at: tick.now)
                }
                if index == tap.tick {
                    gesture = SubjectTap(x: tap.x / labels.width, y: tap.y / labels.height)
                }
                if let result = gesture?.update(&tracker, in: frames, requiring: required,
                                                crop: region, interior: region, at: tick.now) {
                    active = true
                    return result
                }
                if !active {
                    return tracker.track([], requiring: required, crop: region, interior: region, at: tick.now)
                }
            }
            let result = tracker.track(frames, requiring: required, crop: region, interior: region, at: tick.now)
            if result.state == .lost { active = false }
            return result
        }
        var originalGesture: SubjectTap?
        var maskedGesture: SubjectTap?
        var originalActive = false
        var maskedActive = false

        for (index, tick) in ticks.enumerated() {
            func analyze(_ result: TrackingResult) -> PoseQuality {
                guard let luminance else { return analyzer.update(result, interior: region) }
                return luminance.withUnsafeBytes { raw in
                    let bytes = raw.bindMemory(to: UInt8.self)
                    let start = index * frameBytes
                    return analyzer.update(result, interior: region,
                        luminance: UnsafeBufferPointer(rebasing: bytes[start..<(start + frameBytes)]),
                        bytesPerRow: rowBytes)
                }
            }
            let frames = try tick.frames.map { try frame($0) }
            let original = match(&tracker, frames: frames, tick: tick, index: index, active: &originalActive, gesture: &originalGesture)
            if let tap, originalActive, !report.tapAcquired {
                report.tapAcquired = true
                report.tapDelayFrames = index - tap.tick
            }
            let window = windows[windowIndex]
            let offset = index - window.start
            guard (0...2).contains(offset) else {
                let result = match(&masked, frames: frames, tick: tick, index: index, active: &maskedActive, gesture: &maskedGesture)
                _ = analyze(result)
                continue
            }

            let left = window.side == "left"
            let wrist: Joint = left ? .leftWrist : .rightWrist
            let shoulder: Joint = left ? .leftShoulder : .rightShoulder
            let hip: Joint = left ? .leftHip : .rightHip
            let truth = window.samples[offset]
            let torso = hypot(truth[2] - truth[4], truth[3] - truth[5])
            let matches = frames.indices.compactMap { i -> (index: Int, flipped: Bool)? in
                func error(_ a: Joint, _ b: Joint) -> Double {
                    guard let a = frames[i][a], let b = frames[i][b],
                          min(a.confidence, b.confidence) >= 0.3 else { return .infinity }
                    let da = hypot(a.x * labels.width - truth[2], a.y * labels.height - truth[3])
                    let db = hypot(b.x * labels.width - truth[4], b.y * labels.height - truth[5])
                    return max(da, db)
                }
                let direct = error(shoulder, hip)
                let reverse = alignSides
                    ? error(left ? .rightShoulder : .leftShoulder, left ? .rightHip : .leftHip)
                    : .infinity
                // Compare only visible torso anchors. Never use the wrist
                // truth to decide which side to conceal.
                let flipped = reverse <= 0.5 * torso &&
                    (direct > 0.5 * torso || reverse + 0.1 * torso < direct)
                guard direct <= 0.5 * torso || flipped else { return nil }
                return (i, flipped)
            }
            let assignment = matches.count == 1 ? matches.first : nil
            let target = assignment?.index
            // Independent diagnostic only. Never alter the mask or official scores.
            if matches.isEmpty {
                let nearby = frames.indices.filter { i in
                    func agrees(_ a: Joint, _ b: Joint) -> Bool {
                        guard let a = frames[i][a], let b = frames[i][b],
                              a.confidence >= 0.50, b.confidence >= 0.20, b.confidence < 0.30 else { return false }
                        return hypot(a.x * labels.width - truth[2], a.y * labels.height - truth[3]) <= 0.20 * torso &&
                               hypot(b.x * labels.width - truth[4], b.y * labels.height - truth[5]) <= 0.20 * torso
                    }
                    return agrees(shoulder, hip) || (alignSides && agrees(left ? .rightShoulder : .leftShoulder,
                                                                         left ? .rightHip : .leftHip))
                }
                if nearby.count == 1, nearby.first == original.detectionIndex { report.weakHipAgreement.append(index) }
            }
            let detectionWrist: Joint = assignment?.flipped == true ? (left ? .rightWrist : .leftWrist) : wrist
            if assignment?.flipped == true { report.torsoSideRealignments += 1 }

            report.diagnostics.append(.init(tick: index, detections: frames.count, targetMatched: target != nil,
                                            reason: original.reason.rawValue, selectedIndex: original.detectionIndex,
                                            correct: target != nil && original.detectionIndex == target))
            report.labeledTicks += 1
            if original.swapped { report.trackerSideSwaps += 1 }
            if target != nil { report.matchedTargets += 1 }
            switch (target, original.detectionIndex) {
            case (_, nil): report.withheld += 1
            case (nil, _): report.unresolvedSelected += 1
            case (let expected?, let chosen?):
                if expected == chosen { report.correctIdentity += 1 }
                else { report.wrongIdentity += 1 }
            }

            var inputs = frames
            if offset < 2, let target { inputs[target] = try frame(tick.frames[target], masking: detectionWrist) }
            let result = match(&masked, frames: inputs, tick: tick, index: index, active: &maskedActive, gesture: &maskedGesture)
            let quality = analyze(result)
            let outputWrist: Joint = result.swapped
                ? (detectionWrist == .leftWrist ? .rightWrist : .leftWrist)
                : detectionWrist
            let onTarget = target != nil && result.detectionIndex == target
            if offset < 2 {
                if onTarget && quality.imagePredictions.contains(outputWrist) { report.imagePredictedTicks += 1 }
                let measuredWrist = target.flatMap { frames[$0][detectionWrist] }
                detectorErrors.append(measuredWrist.map {
                    hypot($0.x * labels.width - truth[0], $0.y * labels.height - truth[1]) / torso
                })
                if onTarget, case let .predicted(x, y, _) = quality.display[outputWrist] {
                    errors.append(hypot(x * labels.width - truth[0], y * labels.height - truth[1]) / torso)
                } else {
                    errors.append(nil)
                }
            } else {
                let measured: Bool
                if case .smoothed = quality.display[outputWrist] { measured = onTarget }
                else { measured = false }
                let result = WindowResult(start: window.start, errorsInTorsoLengths: errors,
                                          detectorErrorsInTorsoLengths: detectorErrors, measuredReturn: measured)
                report.windows.append(result)
                if result.recovered { report.recovered += 1 }
                errors.removeAll()
                detectorErrors.removeAll()
                windowIndex += 1
                if windowIndex == windows.count { break }
            }
        }
        return report
    }

    private static func frame(_ input: FixtureFrame, masking: Joint? = nil) throws -> Frame {
        var samples: [Joint: Sample] = [:]
        for p in input.joints {
            guard let joint = Joint(rawValue: UInt32(p.id)), p.x.isFinite, p.y.isFinite,
                  samples[joint] == nil else { throw FixtureError("invalid reviewed fixture joint") }
            if joint != masking { samples[joint] = Sample(x: p.x, y: p.y, confidence: p.confidence) }
        }
        return Frame(width: input.width, height: input.height, timestamp: input.timestamp, samples: samples)
    }
}
