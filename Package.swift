// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KnulliConnector",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "KnulliConnector", targets: ["KnulliConnector"]),
        .executable(name: "ConnectorTests", targets: ["ConnectorTests"]),
        .library(name: "KnulliCore", targets: ["KnulliCore"]),
    ],
    targets: [
        .target(
            name: "KnulliCore",
            path: "Sources/KnulliCore"
        ),
        .executableTarget(
            name: "KnulliConnector",
            dependencies: ["KnulliCore"],
            path: "Sources/KnulliConnector"
        ),
        .executableTarget(
            name: "ConnectorTests",
            dependencies: ["KnulliCore"],
            path: "Tests/KnulliCoreTests"
        ),
    ]
)
