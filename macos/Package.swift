// swift-tools-version: 6.1
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "AirLane",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "AirLaneUpdater", targets: ["AirLaneUpdater"]),
    ],
    targets: [
        .target(
            name: "AirLaneUpdater"
        ),
        .target(
            name: "AirLaneDragHandoff"
        ),
        .target(
            name: "AirLaneAutomationSupport"
        ),
        .target(
            name: "AirLaneConsoleSupport",
            dependencies: [
                "AirLaneRuntimeCore",
            ]
        ),
        .target(
            name: "AirLaneDiscoverySupport"
        ),
        .target(
            name: "AirLaneRuntimeCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
            ]
        ),
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .executableTarget(
            name: "AirLane",
            dependencies: [
                "AirLaneDragHandoff",
                "AirLaneAutomationSupport",
                "AirLaneConsoleSupport",
                "AirLaneDiscoverySupport",
                "AirLaneRuntimeCore",
                "AirLaneUpdater",
            ],
            exclude: [
                "icon.svg",
                "m3-icon-dynamic-rose-1024px.png",
                "m3-icon-dynamic-rose.svg",
            ],
            linkerSettings: [
                 .linkedFramework("SystemConfiguration"),
                 .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker", "Info.plist"])
            ]
        ),
        .executableTarget(
            name: "AirLaneUpdaterSelfTests",
            dependencies: [
                "AirLaneUpdater",
            ],
            path: "Tests/AirLaneUpdaterSelfTests"
        ),
        .executableTarget(
            name: "AirLaneDragHandoffSelfTests",
            dependencies: [
                "AirLaneDragHandoff",
            ],
            path: "Tests/AirLaneDragHandoffSelfTests"
        ),
        .executableTarget(
            name: "AirLaneAutomationSupportSelfTests",
            dependencies: [
                "AirLaneAutomationSupport",
            ],
            path: "Tests/AirLaneAutomationSupportSelfTests"
        ),
        .executableTarget(
            name: "AirLaneConsoleSupportSelfTests",
            dependencies: [
                "AirLaneConsoleSupport",
            ],
            path: "Tests/AirLaneConsoleSupportSelfTests"
        ),
        .executableTarget(
            name: "AirLaneDiscoverySupportSelfTests",
            dependencies: [
                "AirLaneDiscoverySupport",
            ],
            path: "Tests/AirLaneDiscoverySupportSelfTests"
        ),
        .executableTarget(
            name: "AirLaneRuntimeCoreSelfTests",
            dependencies: [
                "AirLaneRuntimeCore",
            ],
            path: "Tests/AirLaneRuntimeCoreSelfTests"
        ),
        .testTarget(
            name: "AirLaneSingleInstanceTests",
            dependencies: [
                "AirLane",
            ],
            path: "Tests/AirLaneSingleInstanceTests"
        ),
        .testTarget(
            name: "AirLaneMenuLocalizationTests",
            dependencies: [
                "AirLane",
                "AirLaneConsoleSupport",
                "AirLaneRuntimeCore",
            ],
            path: "Tests/AirLaneMenuLocalizationTests"
        ),
        .testTarget(
            name: "AirLaneAppearanceMatrixTests",
            dependencies: [
                "AirLane",
            ],
            path: "Tests/AirLaneAppearanceMatrixTests"
        ),
        .testTarget(
            name: "AirLaneNotificationSettingsTests",
            dependencies: [
                "AirLane",
                "AirLaneRuntimeCore",
            ],
            path: "Tests/AirLaneNotificationSettingsTests"
        ),
    ]
)
