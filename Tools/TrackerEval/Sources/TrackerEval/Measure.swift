import Foundation
import SkeletonMotionTracker
import TrackerCore

struct MeasureOptions {
    var jumpRatio = 0.35
    var scaleJump = 1.25
}

enum GroundTruth {
    case none
    case asserted
}

struct LatencyStats: Codable {
    var samples: Int
    var meanMs: Double
    var p95Ms: Double
    var maxMs: Double
}

struct LockSegment: Codable {
    var id: Int
    var startNow: Double
    var endNow: Double
    var durationSeconds: Double
    var endedByLoss: Bool
}

struct SwitchEvent: Codable {
    var tick: Int
    var now: Double
    var kind: String
    var detail: String
}

struct MetricsDocument: Codable {
    var fixture: String
    var groundTruth: String
    var ticks: Int
    var ticksWithDetections: Int
    var ticksWithDetectionsRatio: Double
    var ticksWithUsableGeometry: Int
    var ticksWithUsableGeometryRatio: Double
    var detectionsPerTickMean: Double
    var detectionsPerTickMax: Int
    var selectedTicks: Int
    var unselectedTicks: Int
    var unselectedDuringAcquisition: Int
    var withheldWhileLocked: Int
    var withheldWithoutCandidate: Int
    var withheldAmbiguous: Int
    var lockAcquisitions: Int
    var lockLosses: Int
    var locksOpenAtEnd: Int
    var lockSegments: [LockSegment]
    var lockDurationMeanSeconds: Double
    var lockDurationMinSeconds: Double
    var lockDurationMaxSeconds: Double
    var identitySwitches: Int
    var centreJumps: Int
    var scaleJumps: Int
    var identitySwitchEvents: [SwitchEvent]
    var detectorIndexChanges: Int
    var jumpRatio: Double
    var scaleJumpRatio: Double
    var trackerLatency: LatencyStats
    var detectionLatency: LatencyStats?
    var expectationMismatches: Int?
    var repCountError: String
    var warnings: [String]
}

struct StreamJoint: Codable {
    var id: Int
    var name: String
    var x: Double
    var y: Double
    var confidence: Double
    var visible: Bool
}

struct StreamRecord: Codable {
    var tick: Int
    var now: Double
    var selectedIndex: Int?
    var lock: Int?
    var usable: Bool
    var width: Double
    var height: Double
    var joints: [StreamJoint]
}

struct StreamDocument: Codable {
    var fixture: String
    var groundTruth: String
    var jointIds: [String: Int]
    var records: [StreamRecord]
}

enum Measurer {
    static let required: [UInt32] = [0, 3, 4] // shoulder, hip, knee on either side
    static let torso: UInt32 = (1 << 0) | (1 << 3) | (1 << 6) | (1 << 9)
    static let body: UInt32 = 0x0FFF // twelve landmarks, both sides
    static let matching: UInt32 = torso | (1 << 0) | (1 << 3) | (1 << 4)
        | (1 << 6) | (1 << 9) | (1 << 10)

    static func measure(fixture: String, ticks: [FixtureTick], groundTruth: GroundTruth,
                        detectionMs: [Double]?, options: MeasureOptions)
        -> (metrics: MetricsDocument, stream: StreamDocument) {
        var warnings: [String] = []
        var lock = STLock()
        var segments: [LockSegment] = []
        var open: (id: Int, start: Double)?
        var acquisitions = 0
        var losses = 0
        var selected = 0
        var unselectedAcquisition = 0
        var withheld = 0
        var withheldWithoutCandidate = 0
        var withheldAmbiguous = 0
        var usableTicks = 0
        var detectionTicks = 0
        var detectionTotal = 0
        var detectionMax = 0
        var trackerMs: [Double] = []
        var indexChanges = 0
        var centreJumps = 0
        var scaleJumps = 0
        var events: [SwitchEvent] = []
        var mismatches = 0
        var records: [StreamRecord] = []
        var previous: (index: Int, mask: UInt32, frame: FixtureFrame, lock: Int)?
        var previousNow: Double?

        for (tickIndex, tick) in ticks.enumerated() {
            if let previousNow, tick.now <= previousNow {
                warnings.append("tick \(tickIndex) at \(tick.now)s does not advance the clock")
            }
            previousNow = tick.now

            var frames = [STFrame](repeating: STFrame(), count: tick.frames.count)
            for (position, frame) in tick.frames.enumerated() {
                frames[position].width = frame.width
                frames[position].height = frame.height
                frames[position].timestamp = frame.timestamp
                for joint in frame.joints {
                    let sample = STSample(x: joint.x, y: joint.y, confidence: joint.confidence)
                    st_set_sample(&frames[position], UInt32(joint.id), sample)
                }
            }

            let regions = regions(for: tick)
            let lockedBefore = lock.matchedJoints != 0
            let started = DispatchTime.now()
            let index = frames.withUnsafeBufferPointer { buffer in
                required.withUnsafeBufferPointer { need in
                    st_select(&lock, buffer.baseAddress, buffer.count, need.baseAddress,
                              need.count, regions.crop, regions.interior, tick.now)
                }
            }
            trackerMs.append(Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds)
                             / 1_000_000)
            let lockedAfter = lock.matchedJoints != 0
            // The core refreshes its last usable time only for a usable selection.
            let usable = lock.hasUsableTime && lock.lastUsableAt == tick.now

            if !lockedBefore && lockedAfter {
                acquisitions += 1
                open = (segments.count + 1, tick.now)
            } else if lockedBefore && !lockedAfter {
                losses += 1
                if let open {
                    segments.append(LockSegment(id: open.id, startNow: open.start, endNow: tick.now,
                                                durationSeconds: tick.now - open.start,
                                                endedByLoss: true))
                }
                open = nil
            }

            if index >= 0 {
                selected += 1
            } else if lockedBefore && lockedAfter {
                withheld += 1
                if candidates(in: tick.frames, interior: regions.interior) == 0 {
                    withheldWithoutCandidate += 1
                } else {
                    withheldAmbiguous += 1
                }
            } else if !lockedBefore {
                unselectedAcquisition += 1
            }

            if usable { usableTicks += 1 }
            if !tick.frames.isEmpty { detectionTicks += 1 }
            detectionTotal += tick.frames.count
            detectionMax = max(detectionMax, tick.frames.count)
            if groundTruth == .asserted, index != tick.expectedIndex { mismatches += 1 }

            if index >= 0, let lockId = open?.id {
                // The core stores a left/right-corrected pose. Jump checks use that pose,
                // so a label swap that passed the caps is not counted as a new person.
                let frame = trackedFrame(lock.previous)
                let mask = visibleMask(frame, interior: regions.interior)
                if let previous, previous.lock == lockId {
                    if previous.index != index { indexChanges += 1 }
                    let keys = sharedKeys(previous.frame, previous.mask, mask)
                    if let before = box(previous.frame, mask: keys),
                       let after = box(frame, mask: keys), before.diagonal > 0 {
                        let shift = hypot(after.centreX - before.centreX,
                                          after.centreY - before.centreY)
                        if shift > options.jumpRatio * before.diagonal {
                            centreJumps += 1
                            events.append(SwitchEvent(
                                tick: tickIndex, now: tick.now, kind: "centre",
                                detail: String(format: "moved %.3f of the previous body box",
                                               shift / before.diagonal)))
                        }
                        let ratio = after.diagonal / before.diagonal
                        if ratio > options.scaleJump || ratio < 1 / options.scaleJump {
                            scaleJumps += 1
                            events.append(SwitchEvent(
                                tick: tickIndex, now: tick.now, kind: "scale",
                                detail: String(format: "body box ratio %.3f", ratio)))
                        }
                    }
                }
                previous = (index, mask, frame, lockId)
            }

            var joints: [StreamJoint] = []
            if index >= 0 {
                let tracked = trackedFrame(lock.previous)
                for joint in tracked.joints.sorted(by: { $0.id < $1.id }) {
                    let sample = STSample(x: joint.x, y: joint.y, confidence: joint.confidence)
                    joints.append(StreamJoint(id: joint.id, name: jointName(joint.id), x: joint.x,
                                              y: joint.y, confidence: Double(joint.confidence),
                                              visible: st_sample_is_visible(sample, regions.interior)))
                }
            }
            records.append(StreamRecord(
                tick: tickIndex, now: tick.now, selectedIndex: index >= 0 ? index : nil,
                lock: open?.id, usable: usable,
                width: tick.frames.first?.width ?? tick.viewportWidth,
                height: tick.frames.first?.height ?? tick.viewportHeight,
                joints: joints))
        }

        var locksOpenAtEnd = 0
        if let open, let last = ticks.last {
            segments.append(LockSegment(id: open.id, startNow: open.start, endNow: last.now,
                                        durationSeconds: last.now - open.start, endedByLoss: false))
            locksOpenAtEnd = 1
        }

        var detectionLatency: LatencyStats?
        if let detectionMs {
            if detectionMs.count == ticks.count {
                detectionLatency = stats(detectionMs)
            } else {
                warnings.append("the detection sidecar holds \(detectionMs.count) samples for "
                                + "\(ticks.count) ticks and was ignored")
            }
        }

        let durations = segments.map(\.durationSeconds)
        let metrics = MetricsDocument(
            fixture: fixture,
            groundTruth: groundTruth == .asserted ? "asserted" : "none",
            ticks: ticks.count,
            ticksWithDetections: detectionTicks,
            ticksWithDetectionsRatio: ratio(detectionTicks, ticks.count),
            ticksWithUsableGeometry: usableTicks,
            ticksWithUsableGeometryRatio: ratio(usableTicks, ticks.count),
            detectionsPerTickMean: ratio(detectionTotal, ticks.count),
            detectionsPerTickMax: detectionMax,
            selectedTicks: selected,
            unselectedTicks: ticks.count - selected,
            unselectedDuringAcquisition: unselectedAcquisition,
            withheldWhileLocked: withheld,
            withheldWithoutCandidate: withheldWithoutCandidate,
            withheldAmbiguous: withheldAmbiguous,
            lockAcquisitions: acquisitions,
            lockLosses: losses,
            locksOpenAtEnd: locksOpenAtEnd,
            lockSegments: segments,
            lockDurationMeanSeconds: durations.isEmpty ? 0 : durations.reduce(0, +) / Double(durations.count),
            lockDurationMinSeconds: durations.min() ?? 0,
            lockDurationMaxSeconds: durations.max() ?? 0,
            identitySwitches: centreJumps + scaleJumps,
            centreJumps: centreJumps,
            scaleJumps: scaleJumps,
            identitySwitchEvents: events,
            detectorIndexChanges: indexChanges,
            jumpRatio: options.jumpRatio,
            scaleJumpRatio: options.scaleJump,
            trackerLatency: stats(trackerMs),
            detectionLatency: detectionLatency,
            expectationMismatches: groundTruth == .asserted ? mismatches : nil,
            repCountError: "not measured: this repository holds no repetition rules; feed the "
                + "joint stream to the App rules to measure it",
            warnings: warnings)

        var jointIds: [String: Int] = [:]
        for id in 0..<Fixture.jointCount { jointIds[jointName(id)] = id }
        let stream = StreamDocument(fixture: fixture, groundTruth: metrics.groundTruth,
                                    jointIds: jointIds, records: records)
        return (metrics, stream)
    }

    // The replay CLI derives the visible crop from the viewport and the first frame.
    static func regions(for tick: FixtureTick) -> (crop: STRegion, interior: STRegion) {
        let imageWidth = tick.frames.first?.width ?? tick.viewportWidth
        let imageHeight = tick.frames.first?.height ?? tick.viewportHeight
        let scale = min(imageWidth / tick.viewportWidth, imageHeight / tick.viewportHeight)
        let width = tick.viewportWidth * scale / imageWidth
        let height = tick.viewportHeight * scale / imageHeight
        let crop = STRegion(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
        let interior = STRegion(x: crop.x + width * 0.01, y: crop.y + height * 0.01,
                                width: width * 0.98, height: height * 0.98)
        return (crop, interior)
    }

    static func visibleMask(_ frame: FixtureFrame, interior: STRegion) -> UInt32 {
        var mask: UInt32 = 0
        for joint in frame.joints {
            let sample = STSample(x: joint.x, y: joint.y, confidence: joint.confidence)
            if st_sample_is_visible(sample, interior) { mask |= 1 << UInt32(joint.id) }
        }
        return mask
    }

    // Mirrors the core's candidate test, which needs at least two visible matching joints.
    static func candidates(in frames: [FixtureFrame], interior: STRegion) -> Int {
        frames.reduce(0) { total, frame in
            let mask = visibleMask(frame, interior: interior) & matching
            return total + (mask != 0 && (mask & (mask - 1)) != 0 ? 1 : 0)
        }
    }

    // Same key rule as matchCost: a torso box smaller than 4% of the image height
    // is a degenerate shoulder pair, not the body. Fall back to the shared landmarks.
    static func sharedKeys(_ before: FixtureFrame, _ beforeMask: UInt32, _ afterMask: UInt32) -> UInt32 {
        let shared = beforeMask & afterMask
        let torsoShared = shared & torso
        if torsoShared != 0, (torsoShared & (torsoShared - 1)) != 0,
           let torsoBox = box(before, mask: torsoShared),
           torsoBox.diagonal >= before.height * 0.04 {
            return torsoShared
        }
        let bodyShared = shared & body
        if bodyShared != 0, (bodyShared & (bodyShared - 1)) != 0 { return bodyShared }
        return shared & matching
    }

    static func trackedFrame(_ frame: STFrame) -> FixtureFrame {
        var copy = frame
        let present = copy.present
        let joints: [FixtureJoint] = withUnsafePointer(to: &copy) { pointer in
            let base = UnsafeRawPointer(pointer)
                .advanced(by: MemoryLayout<STFrame>.offset(of: \.samples) ?? 0)
                .assumingMemoryBound(to: STSample.self)
            var joints: [FixtureJoint] = []
            joints.reserveCapacity(Fixture.jointCount)
            for id in 0..<Fixture.jointCount {
                if (present & (1 << UInt32(id))) == 0 { continue }
                let sample = base[id]
                joints.append(FixtureJoint(id: id, x: sample.x, y: sample.y,
                                           confidence: sample.confidence))
            }
            return joints
        }
        return FixtureFrame(width: frame.width, height: frame.height, timestamp: frame.timestamp,
                            joints: joints)
    }

    struct BodyBox {
        var centreX: Double
        var centreY: Double
        var diagonal: Double
    }

    static func box(_ frame: FixtureFrame, mask: UInt32) -> BodyBox? {
        var minX = Double.infinity
        var minY = Double.infinity
        var maxX = -Double.infinity
        var maxY = -Double.infinity
        var count = 0
        for joint in frame.joints where mask & (1 << UInt32(joint.id)) != 0 {
            let x = joint.x * frame.width
            let y = joint.y * frame.height
            minX = min(minX, x)
            maxX = max(maxX, x)
            minY = min(minY, y)
            maxY = max(maxY, y)
            count += 1
        }
        guard count >= 2 else { return nil }
        let width = max(0, maxX - minX)
        let height = max(0, maxY - minY)
        return BodyBox(centreX: (minX + maxX) / 2, centreY: (minY + maxY) / 2,
                       diagonal: (width * width + height * height).squareRoot())
    }

    static func stats(_ values: [Double]) -> LatencyStats {
        guard !values.isEmpty else { return LatencyStats(samples: 0, meanMs: 0, p95Ms: 0, maxMs: 0) }
        let sorted = values.sorted()
        let rank = Int((0.95 * Double(sorted.count)).rounded(.up)) - 1
        return LatencyStats(samples: values.count,
                            meanMs: values.reduce(0, +) / Double(values.count),
                            p95Ms: sorted[min(max(rank, 0), sorted.count - 1)],
                            maxMs: sorted[sorted.count - 1])
    }

    private static func ratio(_ part: Int, _ whole: Int) -> Double {
        whole == 0 ? 0 : Double(part) / Double(whole)
    }

    static func jointName(_ id: Int) -> String {
        guard let joint = Joint(rawValue: UInt32(id)) else { return "joint\(id)" }
        switch joint {
        case .leftShoulder: return "leftShoulder"
        case .leftElbow: return "leftElbow"
        case .leftWrist: return "leftWrist"
        case .leftHip: return "leftHip"
        case .leftKnee: return "leftKnee"
        case .leftAnkle: return "leftAnkle"
        case .rightShoulder: return "rightShoulder"
        case .rightElbow: return "rightElbow"
        case .rightWrist: return "rightWrist"
        case .rightHip: return "rightHip"
        case .rightKnee: return "rightKnee"
        case .rightAnkle: return "rightAnkle"
        case .nose: return "nose"
        case .neck: return "neck"
        case .root: return "root"
        case .leftEye: return "leftEye"
        case .rightEye: return "rightEye"
        case .leftEar: return "leftEar"
        case .rightEar: return "rightEar"
        }
    }
}
