import SkeletonMotionTracker

var tracker = SubjectTracker()
var analyzer = PoseQualityAnalyzer(scoring: [.leftShoulder, .leftElbow, .leftWrist])
let full = Region(x: 0, y: 0, width: 1, height: 1)
let arm = Frame(width: 640, height: 480, timestamp: 0, samples: [
    .leftShoulder: Sample(x: 0.4, y: 0.2, confidence: 0.9),
    .leftElbow: Sample(x: 0.4, y: 0.4, confidence: 0.9),
    .leftWrist: Sample(x: 0.6, y: 0.5, confidence: 0.9)
])

for (time, frames) in [(0.0, [arm]), (0.03, []), (1.0, [])] {
    let result = tracker.track(frames, requiring: [.shoulder, .elbow, .wrist],
                               crop: full, interior: full, at: time)
    let quality = analyzer.update(result, interior: full)
    print(time, result.state, result.reason.rawValue, "arm quality", quality.score)
    if let elbow = result.pose?[.leftElbow], result.complete {
        print("elbow", elbow.x, elbow.y, elbow.confidence)
    }
}
tracker.reset()
