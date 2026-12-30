// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SkeletonMotionTracker",
    platforms: [.macOS(.v11), .iOS(.v14)],
    products: [
        .library(name: "SkeletonMotionTracker", targets: ["SkeletonMotionTracker"]),
        .library(name: "TrackerCore", targets: ["TrackerCore"])
    ],
    targets: [
        .target(name: "TrackerCore"),
        .target(name: "SkeletonMotionTracker", dependencies: ["TrackerCore"],
                resources: [.copy("Models")]),
        .testTarget(name: "TrackerTests", dependencies: ["SkeletonMotionTracker"],
                    resources: [.copy("replay.txt")])
    ],
    cxxLanguageStandard: .cxx17
)
