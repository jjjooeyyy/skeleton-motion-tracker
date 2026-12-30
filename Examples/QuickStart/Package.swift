// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "QuickStart",
    platforms: [.macOS(.v11)],
    dependencies: [.package(name: "Tracker", path: "../..")],
    targets: [.executableTarget(name: "QuickStart", dependencies: [
        .product(name: "SkeletonMotionTracker", package: "Tracker")
    ], path: "Sources")]
)
