import TrackerCore

public enum Joint: UInt32, CaseIterable, Sendable {
    case leftShoulder, leftElbow, leftWrist, leftHip, leftKnee, leftAnkle
    case rightShoulder, rightElbow, rightWrist, rightHip, rightKnee, rightAnkle
    case nose, neck, root, leftEye, rightEye, leftEar, rightEar
}

public enum Landmark: UInt32, Sendable {
    case shoulder, elbow, wrist, hip, knee, ankle
}

public struct Sample: Sendable {
    let raw: STSample

    public init(x: Double, y: Double, confidence: Float) {
        raw = STSample(x: x, y: y, confidence: confidence)
    }
}

public struct Frame {
    let raw: STFrame

    public init(width: Double, height: Double, timestamp: Double, samples: [Joint: Sample]) {
        var frame = STFrame()
        frame.width = width
        frame.height = height
        frame.timestamp = timestamp
        for (joint, sample) in samples {
            st_set_sample(&frame, joint.rawValue, sample.raw)
        }
        raw = frame
    }
}

public struct Region {
    let raw: STRegion

    public init(x: Double, y: Double, width: Double, height: Double) {
        raw = STRegion(x: x, y: y, width: width, height: height)
    }

    public func contains(_ sample: Sample) -> Bool {
        st_sample_is_visible(sample.raw, raw)
    }
}

public struct SubjectTracker: Sendable {
    public static var lossGrace: Double { st_loss_grace() }
    private var lock = STLock()

    public init() {}

    public mutating func select(_ frames: [Frame], requiring landmarks: [Landmark],
                                crop: Region, interior: Region, at now: Double) -> Int? {
        let frames = frames.map(\.raw)
        let required = landmarks.map(\.rawValue)
        let index = st_select(&lock, frames, frames.count, required, required.count, crop.raw, interior.raw, now)
        return index >= 0 ? index : nil
    }

    public mutating func reset() {
        st_reset(&lock)
    }
}
