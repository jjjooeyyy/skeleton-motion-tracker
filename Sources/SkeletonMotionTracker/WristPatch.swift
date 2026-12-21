import Foundation

/// A small measured template. No camera buffers or generated points are retained.
struct WristPatch: Sendable {
    let values: [Int]
    let step: Int
    let x, y: Int
    let width, height: Int

    init?(pixels: UnsafeBufferPointer<UInt8>, stride: Int, frame: Frame, sample: Sample) {
        guard frame.width >= 16, frame.height >= 16, frame.width <= 16384, frame.height <= 16384,
              sample.x >= 0, sample.x < 1, sample.y >= 0, sample.y < 1 else { return nil }
        width = Int(frame.width)
        height = Int(frame.height)
        guard stride >= width, stride <= pixels.count / height else { return nil }
        step = max(1, height / 360)
        x = Int(sample.x * frame.width)
        y = Int(sample.y * frame.height)
        let margin = 4 * step
        guard x >= margin, y >= margin, x + margin < width, y + margin < height else { return nil }
        var patch = [Int]()
        for row in -4...4 {
            for col in -4...4 { patch.append(Int(pixels[(y + row * step) * stride + x + col * step])) }
        }
        guard patch.max()! - patch.min()! >= 32 else { return nil }
        values = patch
    }

    // Search around the kinematic estimate. Reject repeated texture,
    // high residuals and peaks at the search boundary.
    func match(_ pixels: UnsafeBufferPointer<UInt8>, stride: Int,
               near motion: SIMD2<Double>) -> SIMD2<Double>? {
        guard stride >= width, stride <= pixels.count / height,
              abs(motion.x) <= 0.1, abs(motion.y) <= 0.1 else { return nil }
        let cx = x + Int((motion.x * Double(width)).rounded())
        let cy = y + Int((motion.y * Double(height)).rounded())
        let margin = 9 * step
        guard cx >= margin, cy >= margin, cx + margin < width, cy + margin < height else { return nil }
        var scores = [Int]()
        var best = Int.max, bx = 0, by = 0
        for j in -5...5 {
            for i in -5...5 {
                var cost = 0
                for row in -4...4 {
                    let start = (cy + (j + row) * step) * stride + cx + (i - 4) * step
                    for col in 0...8 {
                        cost += abs(Int(pixels[start + col * step]) - values[(row + 4) * 9 + col])
                    }
                }
                scores.append(cost)
                if cost < best { best = cost; bx = i; by = j }
            }
        }
        guard abs(bx) < 5, abs(by) < 5, best <= 81 * 16 else { return nil }
        for (k, cost) in scores.enumerated() where abs(k % 11 - 5 - bx) > 1 || abs(k / 11 - 5 - by) > 1 {
            if cost < best + max(81, best / 5) { return nil }
        }
        return SIMD2(Double(cx + bx * step - x) / Double(width),
                     Double(cy + by * step - y) / Double(height))
    }
}
