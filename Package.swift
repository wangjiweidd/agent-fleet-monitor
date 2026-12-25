// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AgentFleetMonitor",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "FleetCore", targets: ["FleetCore"]),
        .library(name: "FleetAdapters", targets: ["FleetAdapters"]),
        .executable(name: "fleet-probe", targets: ["FleetProbe"]),
        .executable(name: "fleet-monitor", targets: ["FleetApp"]),
        .executable(name: "fleet-run", targets: ["FleetRun"]),
        .executable(name: "fleet-check", targets: ["FleetCheck"]),
        .executable(name: "fleet-gemini-keychain", targets: ["FleetGeminiKeychain"]),
    ],
    targets: [
        .executableTarget(name: "FleetGeminiKeychain", path: "Sources/FleetGeminiKeychain"),
        .target(name: "FleetCore", path: "Sources/FleetCore"),
        .target(name: "FleetOrchestration"),
        .executableTarget(name: "FleetRun", dependencies: ["FleetOrchestration"]),
        .target(
            name: "FleetAdapters",
            dependencies: ["FleetCore"],
            path: "Sources/FleetAdapters"
        ),
        .executableTarget(
            name: "FleetProbe",
            dependencies: ["FleetCore", "FleetAdapters"],
            path: "Sources/FleetProbe"
        ),
        .executableTarget(
            name: "FleetApp",
            dependencies: ["FleetCore", "FleetAdapters", "FleetOrchestration"],
            path: "Sources/FleetApp",
            resources: [.copy("Resources")]
        ),
        .executableTarget(
            name: "FleetCheck",
            dependencies: ["FleetCore", "FleetAdapters"],
            path: "Sources/FleetCheck",
            swiftSettings: [.unsafeFlags(["-parse-as-library"])]
        ),
        .testTarget(
            name: "FleetCoreTests",
            dependencies: ["FleetCore"],
            path: "Tests/FleetCoreTests"
        ),
        .testTarget(
            name: "FleetAdaptersTests",
            dependencies: ["FleetCore", "FleetAdapters"],
            path: "Tests/FleetAdaptersTests",
            resources: [.copy("Fixtures")]
        ),
    ]
)
