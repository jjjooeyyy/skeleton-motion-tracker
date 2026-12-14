// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "QuickStart",
    dependencies: [.package(name: "Tracker", path: "../..")],
    targets: [.executableTarget(name: "QuickStart", dependencies: [
        .product(name: "SkeletonMotionTracker", package: "Tracker")
    ], path: "Sources")]
)
