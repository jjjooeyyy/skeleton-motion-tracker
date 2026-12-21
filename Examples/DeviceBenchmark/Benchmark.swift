import SkeletonMotionTracker
import SwiftUI
import os.signpost

@main
struct BenchmarkApp: App {
    var body: some Scene {
        WindowGroup { BenchmarkView() }
    }
}

private struct BenchmarkView: View {
    @State private var surface = BenchmarkSurface()
    @State private var cameraMode = false
    @State private var report = "Ready"
    @State private var run: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 20) {
            Text(report).font(.system(.body, design: .monospaced))
            if cameraMode {
                Text("Tap a gray torso marker to select.")
                BenchmarkSurfaceView(surface: surface).frame(height: 280)
            }
            Button("Run 60-second camera benchmark") { start(camera: true) }.disabled(run != nil)
            Button("Run 60-second replay") { start() }.disabled(run != nil)
        }
        .padding()
        .task {
            let args = ProcessInfo.processInfo.arguments
            if run == nil, args.contains("--camera") || args.contains("--autorun") || args.contains("--baseline") {
                start(camera: args.contains("--camera"))
            }
        }
    }

    private static func record(_ line: String) {
        let data = Data("BENCHMARK \(line)\n".utf8)
        FileHandle.standardOutput.write(data)
        if let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            try? data.write(to: directory.appendingPathComponent("benchmark.txt"), options: .atomic)
        }
    }

    private func start(camera: Bool = false) {
        cameraMode = camera
        surface.reset()
        let baseline = ProcessInfo.processInfo.arguments.contains("--baseline")
        report = camera ? "Running camera benchmark" : "Running 30 fps replay"
        run = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            UIDevice.current.isBatteryMonitoringEnabled = true
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                UIDevice.current.isBatteryMonitoringEnabled = false
                run = nil
            }
            Self.record("START mode=\(baseline ? "baseline" : "TCN")")
            let battery = UIDevice.current.batteryLevel
            let power = UIDevice.current.batteryState.rawValue
            let thermal = ProcessInfo.processInfo.thermalState.rawValue
            do {
                let result: String
                if camera {
                    let exercise: PoseQualityAnalyzer.Exercise = ProcessInfo.processInfo.arguments.contains(where: { ["--push-up-views", "--rtmpose"].contains($0) })
                        ? .pushUp : .bicepCurl
                    let model = try await Task.detached(priority: .userInitiated) {
                        baseline ? nil : try WristTCN(exercise: exercise)
                    }.value
                    let benchmark = CameraBenchmark(model: model, exercise: exercise) { frame in
                        surface.update(frame)
                        if let accepted = frame.tapAccepted {
                            report = accepted ? "Subject locked" : "Could not select. Tap a clear torso."
                        }
                    }
                    surface.onTap = { [weak benchmark] point in benchmark?.selectSubject(at: point) }
                    defer { surface.onTap = nil }
                    let timing = try await benchmark.measure(seconds: 60)
                    result = "mode=camera-\(baseline ? "baseline" : "TCN") \(timing) \(surface.metrics)"
                } else {
                    result = try await Task.detached(priority: .userInitiated) {
                        try Replay.measure(baseline: baseline)
                    }.value
                }
                let endBattery = UIDevice.current.batteryLevel
                let endThermal = ProcessInfo.processInfo.thermalState.rawValue
                report = "\(result) battery=\(battery)→\(endBattery) batteryState=\(power)→\(UIDevice.current.batteryState.rawValue) thermal=\(thermal)→\(endThermal)"
                Self.record(report)
            } catch {
                report = error.localizedDescription
                Self.record("ERROR \(report)")
            }
        }
    }
}

private enum Replay {
    static func measure(baseline: Bool) throws -> String {
        let model = baseline ? nil : try WristTCN()
        var analyzer = PoseQualityAnalyzer(tcn: model, exercise: .bicepCurl)
        var tracker = SubjectTracker()
        let region = Region(x: 0, y: 0, width: 1, height: 1)
        let log = OSLog(subsystem: "com.liftwise.trackerbenchmark", category: .pointsOfInterest)
        let clock = DispatchTime.now().uptimeNanoseconds
        let interval: UInt64 = 33_333_333
        var latency: [Double] = []
        var inferredLatency: [Double] = []
        var skipped = 0
        var index = 0
        while index < 1_800 {
            let deadline = clock + UInt64(index) * interval
            let now = DispatchTime.now().uptimeNanoseconds
            if now > deadline + interval {
                skipped += 1
                index += 1
                continue
            }
            if now < deadline { Thread.sleep(forTimeInterval: Double(deadline - now) / 1e9) }
            let time = Double(index) / 30
            let wristHidden = index % 30 == 25 || index % 30 == 26
            var body: [Joint: Sample] = [.leftShoulder: Sample(x: 0.38, y: 0.2, confidence: 1),
                                          .leftHip: Sample(x: 0.38, y: 0.58, confidence: 1),
                                          .leftKnee: Sample(x: 0.38, y: 0.75, confidence: 1)]
            let elbow = 0.40 + 0.02 * sin(time * 3)
            body[.leftElbow] = Sample(x: elbow, y: 0.38, confidence: 1)
            if !wristHidden {
                body[.leftWrist] = Sample(x: elbow + 0.10, y: 0.51 + 0.03 * sin(time * 3), confidence: 1)
            }
            for (left, right) in [(Joint.leftShoulder, Joint.rightShoulder), (.leftHip, .rightHip),
                                  (.leftElbow, .rightElbow), (.leftKnee, .rightKnee)] {
                if let p = body[left] { body[right] = Sample(x: p.x + 0.14, y: p.y, confidence: 1) }
            }
            let frame = Frame(width: 720, height: 1280, timestamp: time, samples: body)
            let start = DispatchTime.now().uptimeNanoseconds
            let id = OSSignpostID(log: log)
            os_signpost(.begin, log: log, name: "Pose replay frame", signpostID: id)
            let match = tracker.track([frame], requiring: [.shoulder, .hip, .knee],
                                      crop: region, interior: region, at: time)
            let quality = analyzer.update(match, interior: region)
            os_signpost(.end, log: log, name: "Pose replay frame", signpostID: id)
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            latency.append(ms)
            if !quality.temporalPredictions.isEmpty { inferredLatency.append(ms) }
            index += 1
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - clock) / 1e9
        func p95(_ samples: [Double]) -> String {
            guard !samples.isEmpty else { return "n/a" }
            let sorted = samples.sorted()
            return String(format: "%.3f", sorted[Int(Double(sorted.count - 1) * 0.95)])
        }
        let fps = String(format: "%.2f", Double(latency.count) / elapsed)
        return "mode=\(baseline ? "baseline" : "TCN") fps=\(fps) skipped=\(skipped) p95_ms=\(p95(latency)) inferred_frames=\(inferredLatency.count) inferred_p95_ms=\(p95(inferredLatency))"
    }
}
