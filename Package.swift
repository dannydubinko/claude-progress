// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Progress",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "progress", targets: ["progress"]),
        .executable(name: "ProgressApp", targets: ["ProgressApp"]),
    ],
    targets: [
        .target(name: "ProgressCore"),
        .executableTarget(name: "progress", dependencies: ["ProgressCore"]),
        .executableTarget(name: "ProgressApp", dependencies: ["ProgressCore"]),
    ]
)
