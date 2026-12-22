import Foundation
import SkeletonMotionTracker

// Run from the frozen cache directory. Each subject gets an independent tracker.
let region = Region(x: 0, y: 0, width: 1, height: 1)
let required: [Landmark] = [.shoulder, .hip, .knee]
// Optional diagnostics only. Never feed evidence from a different wrist or
// an unverified detection back into the frozen score.
let auditWrist = CommandLine.arguments.contains("--wrist-audit")
var audit = ["subject,visible,mode,dt,reason,matches,selected,torsoError,wristStatus,confidence,error,oppositeError,measured,swapped"]
// P4 uses only the original clear events. Missing wrists cannot score.
let visibility = CommandLine.arguments.contains("--visibility")
let perFrame = visibility || CommandLine.arguments.contains("--frame-labels")
var labels = [String: [Double]]()
if visibility {
    for line in try String(contentsOfFile: "points", encoding: .utf8).split(separator: "\n") {
        let row = line.split(separator: " ")
        let clear = row[2] == "C"
        precondition(["C", "H", "P", "U"].contains(row[2]) && row.count == (clear ? 9 : 7))
        let key = row.prefix(2).joined(separator: " ")
        precondition(labels[key] == nil)
        // Missing torso truth cannot establish identity. Never borrow a wrist.
        labels[key] = row[3...6].contains("-") ? [] : row.dropFirst(3).map { Double($0)! }
    }
} else if perFrame {
    for line in try String(contentsOfFile: "../points", encoding: .utf8).split(separator: "\n") {
        let row = line.split(separator: " ")
        precondition(row.count == 10)
        let key = row.prefix(3).joined(separator: " ")
        let hidden = row[9] == "hiddenOrUnclear"
        precondition(labels[key] == nil && (hidden || row[9] == "partial" || row[9] == "visible"))
        labels[key] = row[3...(hidden ? 6 : 8)].map { Double($0)! }
    }
    precondition(labels.count == 150)
}
var subject = [String]()
for line in try String(contentsOfFile: "labels", encoding: .utf8).split(separator: "\n") {
    if line.first == "#" { continue }
    let fields = line.split(separator: " ").map(String.init)
    if fields.count == 6 { subject = fields; continue }
    precondition(fields.count == 11)
    if fields[2] == "U" || (perFrame && fields[2] != "C") { continue }
    let clip = subject[1], nearLeft = subject[2] == "L"
    let tap = Int(subject[3])!, visible = Int(fields[1])!
    let original = fields.dropFirst(3).map { Double($0)! }
    let wrist: Joint = nearLeft ? .rightWrist : .leftWrist
    let ticks = try Fixture.read(contentsOf: URL(fileURLWithPath: "poses/\(clip).detected.txt"))
    precondition(ticks.count > visible+3 && tap < Int(fields[0])! && Int(fields[0])! <= visible-2)
    for mode in ["auto", "tap", "preview"] {
        var tracker = SubjectTracker(acquisitionExercise: .pushUp)
        var analyzer = PoseQualityAnalyzer(exercise: .pushUp)
        var gesture = SubjectTap(x: Double(subject[4])!/640, y: Double(subject[5])!/360)
        var active = mode == "auto", acquired = false
        var lastLock: UInt64?
        for i in (clip == "r" ? 18 : 0)...(visible+3) {
            if mode == "tap" && i < tap { continue }
            let tick = ticks[i]
            let frames = tick.frames.map { f -> Frame in
                precondition(f.width == 640 && f.height == 360)
                var points = [Joint: Sample]()
                for p in f.joints {
                    points[Joint(rawValue: UInt32(p.id))!] = Sample(x: p.x, y: p.y, confidence: p.confidence)
                }
                return Frame(width: f.width, height: f.height, timestamp: f.timestamp, samples: points)
            }
            let result: TrackingResult?
            if !active && gesture.finished {
                // A rejected tap is terminal. Keep emitting missed events.
                result = nil
            } else if !active && i >= tap {
                result = gesture.update(&tracker, in: frames, requiring: required,
                                        crop: region, interior: region, at: tick.now)
                active = result != nil
                // Keep the original frame trace on stdout. Repeated events can
                // share one physical tap, identified by clip, subject and tap.
                let state = active ? "locked" : (gesture.finished ? "rejected" : "pending")
                let audit = [clip, subject[0], mode, String(visible), String(tap), subject[4],
                             subject[5], String(i), String(frames.count), state,
                             String(result?.detectionIndex ?? -1)]
                FileHandle.standardError.write(Data((audit.joined(separator: " ") + "\n").utf8))
            } else {
                result = tracker.track(frames, requiring: required, crop: region, interior: region, at: tick.now)
            }
            var measured = false
            if let result {
                if case .smoothed = analyzer.update(result, interior: region).display[wrist] { measured = true }
            }
            let lock = result?.lockID
            let lost = acquired && (lock == nil || lock != lastLock)
            if active, let lock { acquired = true; lastLock = lock }
            guard i >= (visibility ? Int(fields[0])! : visible-2) else { continue }
            let dt = i-visible
            let key = visibility ? "\(subject[0]) \(i)" : "\(subject[0]) \(visible) \(dt)"
            let reference = perFrame ? labels[key]! : original
            if reference.isEmpty {
                print(subject[0], visible, fields[2], mode, dt, lock.map(String.init) ?? "-", acquired, lost,
                      -1, result?.detectionIndex ?? -1, Double.infinity, false)
                continue
            }
            let length = hypot(reference[0]-reference[2], reference[1]-reference[3])
            precondition(length > 0)
            func error(_ p: Sample?, _ x: Double, _ y: Double) -> Double {
                guard let p, p.confidence >= 0.3 else { return .infinity }
                return hypot(p.x*640-x, p.y*360-y)/length
            }
            let matches = frames.indices.filter { k in
                let s = frames[k][nearLeft ? .leftShoulder : .rightShoulder]
                let h = frames[k][nearLeft ? .leftHip : .rightHip]
                return max(error(s, reference[0], reference[1]), error(h, reference[2], reference[3])) <= 0.5
            }
            func coordinate(_ j: Int) -> Double {
                if perFrame { return reference.count == 6 ? reference[j] : .infinity }
                return reference[j] + (reference[j+2]-reference[j])*Double(dt)/3
            }
            let e = dt < 0 ? Double.infinity : error(result?.pose?[wrist], coordinate(4), coordinate(5))
            if auditWrist {
                let pose = result?.pose
                let shoulder = pose?[nearLeft ? .leftShoulder : .rightShoulder]
                let hip = pose?[nearLeft ? .leftHip : .rightHip]
                let torso = max(error(shoulder, reference[0], reference[1]),
                                error(hip, reference[2], reference[3]))
                let point = pose?[wrist]
                let status: String
                if dt < 0 { status = "hidden" }
                else if pose == nil { status = "noPose" }
                else if point == nil { status = "missing" }
                else if !e.isFinite { status = "lowConfidence" }
                else { status = e <= 0.10 ? "inside" : "outside" }
                let other = pose?[nearLeft ? .leftWrist : .rightWrist]
                let opposite = dt < 0 ? Double.infinity : error(other, coordinate(4), coordinate(5))
                let row = [subject[0], fields[1], mode, String(dt), result?.reason.rawValue ?? "inactive",
                           String(matches.count), String(result?.detectionIndex ?? -1), String(torso),
                           status, String(point?.confidence ?? 0), String(e), String(opposite),
                           String(measured), String(result?.swapped ?? false)]
                audit.append(row.joined(separator: ","))
            }
            print(subject[0], visible, fields[2], mode, dt, lock.map(String.init) ?? "-", acquired, lost,
                  matches.count == 1 ? matches[0] : -1, result?.detectionIndex ?? -1,
                  e, measured && result?.swapped == false)
        }
    }
}

if auditWrist {
    try (audit.joined(separator: "\n") + "\n").write(toFile: "wrist.csv", atomically: true, encoding: .utf8)
}
