// swift-tools-version: 6.1
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

// The DocC plugin checkout contains symbolic links, which require additional
// privileges on Windows. It is only needed for generating documentation.
#if os(Windows)
let documentationDependencies: [Package.Dependency] = []
#else
let documentationDependencies: [Package.Dependency] = [
    .package(url: "https://github.com/swiftlang/swift-docc-plugin.git", from: "1.5.0")
]
#endif

let package = Package(
    name: "SQLiteKit",
    platforms: [.macOS(.v14), .iOS(.v17), .tvOS(.v17), .watchOS(.v10), .visionOS(.v1)],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other packages.
        .library(
            name: "SQLiteKit",
            targets: ["SQLiteKit"]
        ),
    ],
    traits: [
        .trait(name: "Embedded", description: "Build SQLiteKit in Embedded Swift mode.")
    ],
    dependencies: documentationDependencies,
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .systemLibrary(name: "CSQLite", pkgConfig: "sqlite3", providers: [.apt(["libsqlite3-dev"])]),
        .systemLibrary(name: "CPlatformPOSIX"),
        .target(
            name: "SQLiteKit",
            dependencies: [
                .targetItem(name: "CSQLite", condition: .when(platforms: [.linux, .windows])),
                .targetItem(name: "CPlatformPOSIX", condition: .when(platforms: [.linux], traits: ["Embedded"]))
            ],
            swiftSettings: [
                .enableExperimentalFeature("Embedded", .when(traits: ["Embedded"]))
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3", .when(traits: ["Embedded"])),
                .linkedLibrary("swiftUnicodeDataTables", .when(traits: ["Embedded"])),
                .linkedLibrary("m", .when(platforms: [.linux], traits: ["Embedded"]))
            ]
        ),
        .testTarget(
            name: "SQLiteKitTest",
            dependencies: ["SQLiteKit"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
