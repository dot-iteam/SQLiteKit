// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "EmbeddedSmoke",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(name: "SQLiteKit", path: "../..", traits: ["Embedded"])
    ],
    targets: [
        .executableTarget(
            name: "EmbeddedSmoke",
            dependencies: [.product(name: "SQLiteKit", package: "SQLiteKit")],
            swiftSettings: [.enableExperimentalFeature("Embedded")]
        )
    ]
)
