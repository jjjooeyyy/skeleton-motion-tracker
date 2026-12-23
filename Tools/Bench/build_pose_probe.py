"""Build isolated macOS probes in a new research/cache subdirectory.

Usage: python3 Tools/Bench/build_pose_probe.py buffer-build
MODE=shared|clear|fresh ORDER=OM|MO CAP=empty-directory ./mirror <MirrorHip arguments>
Use the same BGRA stream twice, repeating the last frame and PTS at the end.
For the CLI set MODE only. No code in the production build depends on this file.
"""
from pathlib import Path
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[2]
HOOK = r"""
import CoreVideo
import Foundation

// One serial detector per process. Only capture for single explicit-box runs.
enum Probe {
    static let mode = ProcessInfo.processInfo.environment["MODE"]!
    static let path = ProcessInfo.processInfo.environment["CAP"]
    static var step = 0

    static func save(_ buffer: CVPixelBuffer, _ name: String) throws {
        guard let path else { return }
        precondition(CVPixelBufferLockBaseAddress(buffer, .readOnly) == 0)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        var data = Data()
        let start = CVPixelBufferGetBaseAddress(buffer)!
        for row in 0..<384 {
            let p = start.advanced(by: row * CVPixelBufferGetBytesPerRow(buffer))
            data.append(p.assumingMemoryBound(to: UInt8.self), count: 288 * 4)
        }
        try data.write(to: URL(fileURLWithPath: "\(path)/\(step).\(name)"),
                       options: .withoutOverwriting)
    }

    static func prepare(_ buffer: CVPixelBuffer) throws {
        precondition(["shared", "fresh", "clear"].contains(mode))
        if step == 0 || mode == "fresh" { try save(buffer, "init") }
        if mode == "clear" {
            precondition(CVPixelBufferLockBaseAddress(buffer, []) == 0)
            memset(CVPixelBufferGetBaseAddress(buffer)!, 0,
                   CVPixelBufferGetBytesPerRow(buffer) * 384)
            CVPixelBufferUnlockBaseAddress(buffer, [])
        }
    }
}

// SwiftPM resource shim. This probe does not exercise bundled TCN models.
extension Bundle { static var module: Bundle { .main } }
"""


def once(source, marker, replacement):
    if source.count(marker) != 1:
        raise ValueError(f"Review probe insertion point: {marker}")
    return source.replace(marker, replacement)


def build(name):
    if not name or name in (".", "..") or Path(name).name != name:
        raise ValueError("Expected a new cache directory name")
    work = ROOT / "research/cache" / name
    work.mkdir(parents=True, exist_ok=False)
    core = ROOT / "Sources/TrackerCore"
    sdk = ROOT / "Sources/SkeletonMotionTracker"
    (work / "module.modulemap").write_text(
        f'module TrackerCore {{ header "{core}/include/TrackerCore.h" export * }}\n')
    (work / "hook.swift").write_text(HOOK)
    detector = sdk / "RTMPoseDetector.swift"
    source = detector.read_text()
    render = "            context.render(source.transformed"
    source = once(source, render, """            let input = Probe.mode == "fresh" ? try Self.allocate(288,384) : self.input
            try Probe.prepare(input)
""" + render)
    features = '            let features = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: input)])'
    source = once(source, features, """            try Probe.save(input,"in")
            Probe.step += 1
""" + features)
    (work / detector.name).write_text(source)
    test = (ROOT / "Tools/Bench/MirrorHip.swift").read_text()
    test = once(test, "let f = try run(a,box), g = try run(b,other)", """let f:Frame, g:Frame
            if ProcessInfo.processInfo.environment["ORDER"] == "MO" {
                g = try run(b,other)
                f = try run(a,box)
            } else {
                f = try run(a,box)
                g = try run(b,other)
            }""")
    (work / "test.swift").write_text(test)
    subprocess.run(["clang++", "-std=c++17", "-I", core / "include", "-c",
                    core / "TrackerCore.cpp", "-o", "core.o"], cwd=work, check=True)
    common = ["swiftc", "-I", ".", "-module-cache-path", work / "modules",
              *(p for p in sdk.glob("*.swift") if p != detector),
              detector.name, "hook.swift", "core.o", "-lc++"]
    subprocess.run(common + ["test.swift", "-o", "mirror"], cwd=work, check=True)
    subprocess.run([work / "mirror"], check=True)
    cli = work / "cli"
    cli.mkdir()
    for p in (ROOT / "Tools/TrackerEval/Sources/TrackerEval").glob("*.swift"):
        (cli / p.name).write_text("".join(
            line for line in p.read_text().splitlines(True)
            if not line.endswith("import SkeletonMotionTracker\n")))
    subprocess.run(common + [*cli.glob("*.swift"), "-o", "detect"], cwd=work, check=True)


if __name__ == "__main__":
    build(sys.argv[1])
