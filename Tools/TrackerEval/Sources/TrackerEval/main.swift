import Foundation
import SkeletonMotionTracker

let usage = """
tracker-eval — desktop evaluation for the skeleton motion tracker

  tracker-eval quality-reviewed <fixture> --labels <json> --exercise <exercise> [--luma <gray8>] [--manual-tap true --preview-tap true]
  tracker-eval quality-exercise <folder> --exercise <squat|pushUp|bicepCurl>
  tracker-eval quality-tcn <folder>       score with on-device Core ML TCN
  tracker-eval quality-temporal <folder>  score with experimental wrist inference
  tracker-eval quality <folder>           score seeded *.labeled.txt PoseTrack clips
  tracker-eval detect <video> ... [options]   write one replay fixture per video
  tracker-eval measure <fixture> [options] score a fixture with the tracker core
  tracker-eval run <video> [options]      detect, then measure the result

detect options
  --pose-trace true    save local RTMPose measurements and decisions in --out
  --consensus true     refine matched YOLOX poses with Vision crops
  --people <path>      optional compiled YOLOX People.mlmodelc with --rtmpose
  --rtmpose <path>     compiled RTMPoseX.mlmodelc on upright video
  --push-up-views true   include two quarter-turn Vision passes on upright video
  --out <dir>          output directory (default: ./tracker-eval-out)
  --viewport <WxH>     preview viewport the crop is derived from (default: the video size)
  --stride <n>         use every nth decoded frame (default: 1)
  --max-frames <n>     stop after n processed frames
  --start <seconds>    first presentation time to process
  --duration <seconds> length of the processed window, measured from --start

measure options
  --exercise <name>    squat (default), pushUp, bicepCurl or auto
  --sidecar <json>     detection sidecar written by detect (default: <fixture>.json)
  --json <path>        write the metrics as JSON
  --stream <path>      write the locked subject joint stream as JSON
  --jump-ratio <r>     centre jump threshold as a share of the body box (default: 0.35)
  --scale-jump <r>     body box scale change threshold (default: 1.25)

Detected fixtures carry no ground truth, so the expectation slot holds -1 and
tracker-replay must not be run on them. Use measure instead.
"""

struct Arguments {
    var command: String
    var positional: [String]
    var options: [String: String]

    func value(_ name: String) -> String? { options[name] }
    func int(_ name: String) -> Int? { options[name].flatMap(Int.init) }
    func double(_ name: String) -> Double? { options[name].flatMap(Double.init) }
}

func parseArguments(_ raw: [String]) throws -> Arguments {
    var positional: [String] = []
    var options: [String: String] = [:]
    var index = 0
    while index < raw.count {
        let argument = raw[index]
        if argument.hasPrefix("--") {
            guard index + 1 < raw.count else {
                throw DetectorError("option \(argument) needs a value")
            }
            options[String(argument.dropFirst(2))] = raw[index + 1]
            index += 2
        } else {
            positional.append(argument)
            index += 1
        }
    }
    guard let command = positional.first else { throw DetectorError("a command is required") }
    return Arguments(command: command, positional: Array(positional.dropFirst()), options: options)
}

func detectionOptions(_ arguments: Arguments) throws -> DetectionOptions {
    var options = DetectionOptions()
    if let value = arguments.value("push-up-views") {
        guard ["true", "false"].contains(value) else { throw DetectorError("--push-up-views expects true or false") }
        options.pushUpViews = value == "true"
    }
    if let path = arguments.value("rtmpose") {
        guard !options.pushUpViews else { throw DetectorError("choose one detector") }
        options.rtmpose = URL(fileURLWithPath: path)
    }
    if let path = arguments.value("people") {
        guard options.rtmpose != nil else { throw DetectorError("--people requires --rtmpose") }
        options.people = URL(fileURLWithPath: path)
    }
    if let value = arguments.value("consensus") {
        guard ["true", "false"].contains(value), value == "false" || options.people != nil else {
            throw DetectorError("--consensus true requires --people")
        }
        options.consensus = value == "true"
    }
    if let flag = arguments.value("pose-trace") {
        guard ["true", "false"].contains(flag), flag == "false" || options.rtmpose != nil else {
            throw DetectorError("--pose-trace true requires --rtmpose")
        }
        if flag == "true" { options.traceDirectory = URL(fileURLWithPath: arguments.value("out") ?? "tracker-eval-out") }
    }
    if let viewport = arguments.value("viewport") {
        let parts = viewport.lowercased().split(separator: "x")
        guard parts.count == 2, let width = Double(parts[0]), let height = Double(parts[1]),
              width > 0, height > 0 else {
            throw DetectorError("--viewport expects <width>x<height>, for example 1170x2532")
        }
        options.viewport = (width, height)
    }
    if let stride = arguments.int("stride") {
        guard stride >= 1 else { throw DetectorError("--stride must be at least 1") }
        options.stride = stride
    }
    options.maxFrames = arguments.int("max-frames")
    options.start = arguments.double("start")
    options.duration = arguments.double("duration")
    return options
}

func measureOptions(_ arguments: Arguments) throws -> MeasureOptions {
    var options = MeasureOptions()
    if let name = arguments.value("exercise") {
        guard let exercise = ExerciseProfile(rawValue: name) else {
            throw DetectorError("--exercise expects squat, pushUp, bicepCurl or auto")
        }
        options.exercise = exercise
    }
    if let ratio = arguments.double("jump-ratio") {
        guard ratio > 0 else { throw DetectorError("--jump-ratio must be positive") }
        options.jumpRatio = ratio
    }
    if let ratio = arguments.double("scale-jump") {
        guard ratio > 1 else { throw DetectorError("--scale-jump must be above 1") }
        options.scaleJump = ratio
    }
    return options
}

func defaultSidecar(for fixture: URL) -> URL? {
    guard fixture.lastPathComponent.hasSuffix(".detected.txt") else { return nil }
    let sidecar = fixture.deletingPathExtension().appendingPathExtension("json")
    return FileManager.default.fileExists(atPath: sidecar.path) ? sidecar : nil
}

func encode(_ value: some Encodable, pretty: Bool) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
    return try encoder.encode(value)
}

func report(_ metrics: MetricsDocument) {
    let percent = { (value: Double) in String(format: "%.1f%%", value * 100) }
    print("fixture: \(metrics.fixture)  (ground truth: \(metrics.groundTruth))")
    print("ticks: \(metrics.ticks)   with detections: \(metrics.ticksWithDetections) "
          + "(\(percent(metrics.ticksWithDetectionsRatio)))   with usable geometry: "
          + "\(metrics.ticksWithUsableGeometry) (\(percent(metrics.ticksWithUsableGeometryRatio)))")
    print("detections per tick: mean \(String(format: "%.2f", metrics.detectionsPerTickMean)), "
          + "max \(metrics.detectionsPerTickMax)")
    print("exercise: \(metrics.exercise)  complete: \(metrics.completeSelectedTicks)  swapped: \(metrics.swappedTicks)")
    print("withheld reasons: \(metrics.withheldByReason)")
    print("selected ticks: \(metrics.selectedTicks)   unselected: \(metrics.unselectedTicks) "
          + "(acquisition \(metrics.unselectedDuringAcquisition), withheld while locked "
          + "\(metrics.withheldWhileLocked): ambiguous \(metrics.withheldAmbiguous), "
          + "no candidate \(metrics.withheldWithoutCandidate), lost \(metrics.lockLosses))")
    print("locks: \(metrics.lockAcquisitions) acquired, \(metrics.lockLosses) lost, "
          + "\(metrics.locksOpenAtEnd) still held at the end")
    if metrics.lockSegments.isEmpty {
        print("lock durations: none")
    } else {
        let durations = metrics.lockSegments
            .map { String(format: "%.2f", $0.durationSeconds) + ($0.endedByLoss ? " (lost)" : " (open)") }
            .joined(separator: ", ")
        print("lock durations (s): \(durations)   mean "
              + String(format: "%.2f", metrics.lockDurationMeanSeconds)
              + ", min \(String(format: "%.2f", metrics.lockDurationMinSeconds))"
              + ", max \(String(format: "%.2f", metrics.lockDurationMaxSeconds))")
    }
    print("identity switches (proxy): \(metrics.identitySwitches) "
          + "[centre jumps \(metrics.centreJumps), scale jumps \(metrics.scaleJumps)]   "
          + "detector index changes: \(metrics.detectorIndexChanges)")
    for event in metrics.identitySwitchEvents {
        print("  switch candidate at tick \(event.tick) (\(String(format: "%.3f", event.now))s): "
              + "\(event.kind), \(event.detail)")
    }
    print("tracker latency (ms): mean \(String(format: "%.5f", metrics.trackerLatency.meanMs)) "
          + "p95 \(String(format: "%.5f", metrics.trackerLatency.p95Ms)) "
          + "max \(String(format: "%.5f", metrics.trackerLatency.maxMs)) "
          + "(n=\(metrics.trackerLatency.samples))")
    if let detection = metrics.detectionLatency {
        print("detection latency (ms): mean \(String(format: "%.2f", detection.meanMs)) "
              + "p95 \(String(format: "%.2f", detection.p95Ms)) "
              + "max \(String(format: "%.2f", detection.maxMs)) (n=\(detection.samples))")
    } else {
        print("detection latency: not available (no detection sidecar)")
    }
    if let mismatches = metrics.expectationMismatches {
        print("expectations: \(metrics.ticks - mismatches)/\(metrics.ticks) matched")
    }
    print("rep-count error: \(metrics.repCountError)")
    for warning in metrics.warnings { print("warning: \(warning)") }
}

func runMeasure(fixture: URL, sidecar: URL?, arguments: Arguments) throws {
    let ticks = try Fixture.read(contentsOf: fixture)
    var groundTruth: GroundTruth = fixture.lastPathComponent.hasSuffix(".detected.txt") ? .none : .asserted
    var detectionMs: [Double]?
    if let sidecar {
        let data = try Data(contentsOf: sidecar)
        let decoded = try JSONDecoder().decode(DetectSidecar.self, from: data)
        detectionMs = decoded.perFrameDetectionMs
        groundTruth = decoded.groundTruth == "asserted" ? .asserted : .none
    }
    if groundTruth == .asserted, ticks.contains(where: { $0.expectedIndex < -1 || $0.expectedIndex >= $0.frames.count }) {
        throw DetectorError("expected index must be -1 or point to a detection in the same tick")
    }
    let result = Measurer.measure(fixture: fixture.path, ticks: ticks, groundTruth: groundTruth,
                                  detectionMs: detectionMs, options: try measureOptions(arguments))
    report(result.metrics)
    if let path = arguments.value("json") {
        try encode(result.metrics, pretty: true).write(to: URL(fileURLWithPath: path))
        print("metrics written to \(path)")
    }
    if let path = arguments.value("stream") {
        try encode(result.stream, pretty: false).write(to: URL(fileURLWithPath: path))
        print("joint stream written to \(path)")
    }
}

func runDetect(video: URL, arguments: Arguments, shared: RTMPoseDetector? = nil) async throws -> (fixture: URL, sidecar: URL) {
    let result = try await Detector.detect(video: video, options: try detectionOptions(arguments), shared: shared)
    let directory = URL(fileURLWithPath: arguments.value("out") ?? "tracker-eval-out")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let base = video.deletingPathExtension().lastPathComponent
    let fixture = directory.appendingPathComponent(base + ".detected.txt")
    let sidecar = directory.appendingPathComponent(base + ".detected.json")
    try Fixture.write(result.ticks, to: fixture)
    try encode(Detector.sidecar(for: result, video: video), pretty: true).write(to: sidecar)
    print("video: \(video.path)  \(Int(result.videoWidth))x\(Int(result.videoHeight)) "
          + "@ \(String(format: "%.2f", result.nominalFrameRate)) fps")
    print("read \(result.framesRead) frames, wrote \(result.ticks.count) ticks to \(fixture.path)")
    let withDetections = result.detectionCounts.filter { $0 > 0 }.count
    print("ticks with detections: \(withDetections)/\(result.ticks.count)")
    for warning in result.warnings { print("warning: \(warning)") }
    return (fixture, sidecar)
}

func main() async throws {
    let arguments = try parseArguments(Array(CommandLine.arguments.dropFirst()))
    switch arguments.command {
    case "quality", "quality-temporal", "quality-tcn", "quality-exercise":
        guard let path = arguments.positional.first else { throw DetectorError("quality needs a folder") }
        let files = try FileManager.default.contentsOfDirectory(atPath: path).sorted()
        let exercise = arguments.value("exercise").flatMap(PoseQualityAnalyzer.Exercise.init(rawValue:))
        if arguments.command == "quality-exercise", exercise == nil {
            throw DetectorError("quality-exercise requires --exercise squat, pushUp or bicepCurl")
        }
        let profile = arguments.command == "quality-exercise" ? exercise : nil
        let usesTCN = arguments.command == "quality-tcn" || (profile != nil && profile != .squat)
        var bench = QualityBench(temporalWrist: arguments.command == "quality-temporal",
                                 tcn: usesTCN ? try WristTCN(exercise: profile) : nil, exercise: profile)
        for name in files where name.hasSuffix(".labeled.txt") {
            let directory = URL(fileURLWithPath: path)
            let sidecar = String(name.dropLast(".labeled.txt".count)) + ".crossings.json"
            let indices = files.contains(sidecar)
                ? try JSONDecoder().decode(Set<Int>.self, from: Data(contentsOf: directory.appendingPathComponent(sidecar)))
                : nil
            try bench.add(Fixture.read(contentsOf: directory.appendingPathComponent(name)), crossings: indices)
        }
        let data = try encode(bench.summary(), pretty: true)
        if let output = arguments.value("json") { try data.write(to: URL(fileURLWithPath: output)) }
        print(String(decoding: data, as: UTF8.self))
    case "quality-reviewed":
        guard let path = arguments.positional.first, let labelsPath = arguments.value("labels"),
              let exercise = arguments.value("exercise").flatMap(PoseQualityAnalyzer.Exercise.init(rawValue:)) else {
            throw DetectorError("quality-reviewed requires a fixture, manual labels and an exercise")
        }
        let labels = try JSONDecoder().decode(ReviewedBench.Labels.self,
                                              from: Data(contentsOf: URL(fileURLWithPath: labelsPath)))
        let model = exercise == .squat ? nil : try WristTCN(exercise: exercise)
        let alignment = arguments.value("align-torso-sides")
        if let alignment, !["true", "false"].contains(alignment) {
            throw DetectorError("--align-torso-sides expects true or false")
        }
        let acquisition = arguments.value("motion-acquisition")
        if let acquisition, !["true", "false"].contains(acquisition) {
            throw DetectorError("--motion-acquisition expects true or false")
        }
        let manualTap = arguments.value("manual-tap")
        let preview = arguments.value("preview-tap") ?? "false"
        guard ["true", "false"].contains(preview), preview == "false" || manualTap == "true" else {
            throw DetectorError("--preview-tap true requires --manual-tap true")
        }
        if let manualTap, !["true", "false"].contains(manualTap) {
            throw DetectorError("--manual-tap expects true or false")
        }
        let luminance = try arguments.value("luma").map {
            try Data(contentsOf: URL(fileURLWithPath: $0), options: .mappedIfSafe)
        }
        let report = try ReviewedBench.run(Fixture.read(contentsOf: URL(fileURLWithPath: path)),
                                           labels: labels, exercise: exercise, model: model,
                                           alignSides: alignment == "true", motionAcquisition: acquisition == "true",
                                           manual: manualTap == "true", previewTap: preview == "true", luminance: luminance)
        let data = try encode(report, pretty: true)
        if let output = arguments.value("json") { try data.write(to: URL(fileURLWithPath: output)) }
        print(String(decoding: data, as: UTF8.self))
    case "detect":
        let videos = arguments.positional.map { URL(fileURLWithPath: $0) }
        guard !videos.isEmpty, Set(videos.map { $0.deletingPathExtension().lastPathComponent }).count == videos.count else {
            throw DetectorError("detect needs video paths with distinct names")
        }
        let options = try detectionOptions(arguments)
        let shared = try options.rtmpose.map { try RTMPoseDetector(compiledModel: $0, personModelURL: options.people, consensus: options.consensus) }
        for video in videos {
            _ = try await runDetect(video: video, arguments: arguments, shared: shared)
        }
    case "measure":
        guard let path = arguments.positional.first else {
            throw DetectorError("measure needs a fixture path")
        }
        let fixture = URL(fileURLWithPath: path)
        let sidecar = arguments.value("sidecar").map { URL(fileURLWithPath: $0) }
            ?? defaultSidecar(for: fixture)
        try runMeasure(fixture: fixture, sidecar: sidecar, arguments: arguments)
    case "run":
        guard let path = arguments.positional.first else {
            throw DetectorError("run needs a video path")
        }
        let written = try await runDetect(video: URL(fileURLWithPath: path), arguments: arguments)
        try runMeasure(fixture: written.fixture, sidecar: written.sidecar, arguments: arguments)
    case "help", "--help", "-h":
        print(usage)
    default:
        print(usage)
        throw DetectorError("unknown command '\(arguments.command)'")
    }
}

do {
    try await main()
} catch {
    FileHandle.standardError.write(Data("tracker-eval: \(error)\n".utf8))
    exit(2)
}
