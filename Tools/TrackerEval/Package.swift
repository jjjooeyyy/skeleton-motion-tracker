// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TrackerEval",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "tracker-eval", targets: ["TrackerEval"])],
    dependencies: [.package(path: "../..")],
    targets: [
        .executableTarget(
            name: "TrackerEval",
            dependencies: [
                .product(name: "SkeletonMotionTracker", package: "skeleton-motion-tracker"),
                .product(name: "TrackerCore", package: "skeleton-motion-tracker")
            ]
        )
    ],
    cxxLanguageStandard: .cxx17
)
