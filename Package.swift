// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SplitBar",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "SplitBar", targets: ["TwinSnap"])],
    targets: [
        .target(name: "TwinSnapCore"),
        .executableTarget(name: "TwinSnap", dependencies: ["TwinSnapCore"]),
        .testTarget(name: "TwinSnapCoreTests", dependencies: ["TwinSnapCore"])
    ]
)
