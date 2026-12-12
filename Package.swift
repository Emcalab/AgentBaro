// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AgentBaro",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "UsageCore", targets: ["UsageCore"]),
        .executable(name: "AgentBaro", targets: ["AgentBaroApp"]),
        .executable(name: "UsageCoreCheck", targets: ["UsageCoreCheck"])
    ],
    targets: [
        .target(
            name: "UsageCore",
            path: "Sources/UsageCore"
        ),
        .executableTarget(
            name: "AgentBaroApp",
            dependencies: ["UsageCore"],
            path: "Sources/AgentBaroApp"
        ),
        .executableTarget(
            name: "UsageCoreCheck",
            dependencies: ["UsageCore"],
            path: "Sources/UsageCoreCheck"
        )
    ]
)
