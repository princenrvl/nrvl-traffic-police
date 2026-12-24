// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "TrafficPolice",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "TrafficCore", path: "Sources/TrafficCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "TrafficPolice", dependencies: ["TrafficCore"], path: "Sources/TrafficPolice"),
        .testTarget(name: "TrafficCoreTests", dependencies: ["TrafficCore"], path: "Tests/TrafficCoreTests"),
    ]
)
