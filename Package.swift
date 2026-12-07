// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SplitBar",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "SplitBar", targets: ["TwinSnap"])],
    targets: [
        .binaryTarget(name: "Sparkle", url: "https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-for-Swift-Package-Manager.zip", checksum: "4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a"),
        .target(name: "TwinSnapCore"),
        .executableTarget(name: "TwinSnap", dependencies: ["TwinSnapCore", "Sparkle"]),
        .testTarget(name: "TwinSnapCoreTests", dependencies: ["TwinSnapCore"])
    ]
)
