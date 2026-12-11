import Foundation
import SkeletonMotionTracker
import XCTest

final class ReplayTests: XCTestCase {
    func testReplay() throws {
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "replay", withExtension: "txt"))
        var input = try String(contentsOf: fixture, encoding: .utf8).split(whereSeparator: \.isWhitespace)
            .makeIterator()
        func next() throws -> Double {
            try XCTUnwrap(input.next().flatMap { Double($0) })
        }

        var tracker = SubjectTracker()
        var ticks = 0
        while let now = input.next().flatMap({ Double($0) }) {
            let viewportWidth = try next()
            let viewportHeight = try next()
            _ = try next() // Preview mirror flag for the Swift baseline.
            let count = try Int(next())
            let expected = try Int(next())
            var frames: [Frame] = []
            for _ in 0..<count {
                let width = try next()
                let height = try next()
                let timestamp = try next()
                var samples: [Joint: Sample] = [:]
                for _ in 0..<(try Int(next())) {
                    let joint = try XCTUnwrap(Joint(rawValue: UInt32(next())))
                    samples[joint] = try Sample(x: next(), y: next(), confidence: Float(next()))
                }
                frames.append(Frame(width: width, height: height, timestamp: timestamp, samples: samples))
            }
            let scale = min(360 / viewportWidth, 640 / viewportHeight)
            let width = viewportWidth * scale / 360
            let height = viewportHeight * scale / 640
            let x = (1 - width) / 2
            let y = (1 - height) / 2
            let crop = Region(x: x, y: y, width: width, height: height)
            let interior = Region(x: x + width * 0.01, y: y + height * 0.01,
                                  width: width * 0.98, height: height * 0.98)
            let index = tracker.select(frames, requiring: [.shoulder, .hip, .knee],
                                       crop: crop, interior: interior, at: now)
            XCTAssertEqual(index ?? -1, expected, "tick at \(now)")
            ticks += 1
        }
        XCTAssertGreaterThan(ticks, 0)
        let unit = Region(x: 0, y: 0, width: 1, height: 1)
        XCTAssertTrue(unit.contains(Sample(x: 0, y: 0, confidence: 0.3)))
        XCTAssertFalse(unit.contains(Sample(x: 1, y: 0, confidence: 0.9)))
        XCTAssertFalse(unit.contains(Sample(x: 0.5, y: 0.5, confidence: 0.299)))
    }
}
