// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "Yeoyu", platforms: [.macOS(.v13)],
    targets: [
        .target(name: "Telemetry", linkerSettings: [.linkedFramework("IOKit")]),
        .executableTarget(name: "orm", dependencies: ["Telemetry"]),
        .testTarget(name: "ManagerTests", dependencies: ["orm"])
    ]
)
