import Foundation

struct FixtureJoint {
    let id: Int
    let x: Double
    let y: Double
    let confidence: Float
}

struct FixtureFrame {
    let width: Double
    let height: Double
    let timestamp: Double
    let joints: [FixtureJoint]
}

struct FixtureTick {
    let now: Double
    let viewportWidth: Double
    let viewportHeight: Double
    let mirror: Int
    let expectedIndex: Int
    let frames: [FixtureFrame]
}

struct FixtureError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

private struct TokenReader {
    private let tokens: [Substring]
    private var index = 0

    init(_ text: String) {
        tokens = text.split(whereSeparator: \.isWhitespace)
    }

    mutating func next() -> Substring? {
        guard index < tokens.count else { return nil }
        defer { index += 1 }
        return tokens[index]
    }

    mutating func nextDouble() throws -> Double {
        guard let token = next(), let value = Double(token) else {
            throw FixtureError("expected a number in the fixture")
        }
        return value
    }

    mutating func nextInt() throws -> Int {
        guard let token = next(), let value = Int(token) else {
            throw FixtureError("expected an integer in the fixture")
        }
        return value
    }
}

enum Fixture {
    static let maxFramesPerTick = 100
    static let jointCount = 19

    static func read(contentsOf url: URL) throws -> [FixtureTick] {
        let text = try String(contentsOf: url, encoding: .utf8)
        var reader = TokenReader(text)
        var ticks: [FixtureTick] = []

        while let head = reader.next() {
            guard let now = Double(head) else {
                throw FixtureError("expected a tick time, found '\(head)'")
            }
            let viewportWidth = try reader.nextDouble()
            let viewportHeight = try reader.nextDouble()
            let mirror = try reader.nextInt()
            let frameCount = try reader.nextInt()
            let expectedIndex = try reader.nextInt()
            guard viewportWidth > 0, viewportHeight > 0,
                  frameCount >= 0, frameCount <= maxFramesPerTick else {
                throw FixtureError("invalid tick header at \(now)")
            }

            var frames: [FixtureFrame] = []
            for _ in 0..<frameCount {
                let width = try reader.nextDouble()
                let height = try reader.nextDouble()
                let timestamp = try reader.nextDouble()
                let jointCount = try reader.nextInt()
                guard width > 0, height > 0, jointCount >= 0, jointCount <= Self.jointCount else {
                    throw FixtureError("invalid frame header at tick \(now)")
                }
                if let first = frames.first, first.width != width || first.height != height {
                    throw FixtureError("frames of tick \(now) disagree on image size")
                }
                var joints: [FixtureJoint] = []
                for _ in 0..<jointCount {
                    let id = try reader.nextInt()
                    let x = try reader.nextDouble()
                    let y = try reader.nextDouble()
                    let confidence = Float(try reader.nextDouble())
                    guard id >= 0, id < Self.jointCount, confidence.isFinite else {
                        throw FixtureError("invalid joint at tick \(now)")
                    }
                    joints.append(FixtureJoint(id: id, x: x, y: y, confidence: confidence))
                }
                frames.append(FixtureFrame(width: width, height: height,
                                           timestamp: timestamp, joints: joints))
            }
            ticks.append(FixtureTick(now: now, viewportWidth: viewportWidth,
                                     viewportHeight: viewportHeight, mirror: mirror,
                                     expectedIndex: expectedIndex, frames: frames))
        }
        guard !ticks.isEmpty else { throw FixtureError("fixture has no ticks") }
        return ticks
    }

    static func write(_ ticks: [FixtureTick], to url: URL) throws {
        var text = ""
        text.reserveCapacity(ticks.count * 256)
        for tick in ticks {
            text += "\(number(tick.now)) \(number(tick.viewportWidth)) \(number(tick.viewportHeight))"
            text += " \(tick.mirror) \(tick.frames.count) \(tick.expectedIndex)\n"
            for frame in tick.frames {
                text += "\(number(frame.width)) \(number(frame.height))"
                text += " \(number(frame.timestamp)) \(frame.joints.count)\n"
                for joint in frame.joints {
                    text += "\(joint.id) \(number(joint.x)) \(number(joint.y))"
                    text += " \(number(Double(joint.confidence)))\n"
                }
            }
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    // Nine significant digits keep detector floats exact while staying readable.
    private static func number(_ value: Double) -> String {
        String(format: "%.9g", value)
    }
}
