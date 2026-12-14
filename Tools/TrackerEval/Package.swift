// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TrackerEval",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "tracker-eval", targets: ["TrackerEval"])],
    dependencies: [.package(name: "Tracker", path: "../..")],
    targets: [
        .executableTarget(
            name: "TrackerEval",
            dependencies: [
                .product(name: "SkeletonMotionTracker", package: "Tracker"),
                .product(name: "TrackerCore", package: "Tracker")
            ]
        ),
        .testTarget(name: "TrackerEvalTests", dependencies: ["TrackerEval"])
    ],
    cxxLanguageStandard: .cxx17
)
