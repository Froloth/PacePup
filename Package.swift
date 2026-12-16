// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PacePup",
    defaultLocalization: "ko",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PacePupTelemetry", targets: ["PacePupTelemetry"]),
        .library(name: "PacePupPackKit", targets: ["PacePupPackKit"]),
        .library(name: "PacePupDesktop", targets: ["PacePupDesktop"]),
        .library(name: "PacePupMenuBar", targets: ["PacePupMenuBar"]),
        .executable(name: "PacePupApp", targets: ["PacePupApp"]),
        .executable(name: "pacepup", targets: ["PacePupCLI"])
    ],
    targets: [
        .target(
            name: "PacePupTelemetry",
            linkerSettings: [
                .linkedFramework("IOKit")
            ]
        ),
        .target(
            name: "PacePupPackKit",
            dependencies: ["PacePupTelemetry"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreImage"),
                .linkedFramework("ImageIO")
            ]
        ),
        .target(
            name: "PacePupDesktop",
            dependencies: ["PacePupTelemetry", "PacePupPackKit"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("QuartzCore")
            ]
        ),
        .target(
            name: "PacePupMenuBar",
            dependencies: ["PacePupTelemetry", "PacePupPackKit", "PacePupDesktop"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "PacePupApp",
            dependencies: [
                "PacePupTelemetry",
                "PacePupPackKit",
                "PacePupDesktop",
                "PacePupMenuBar"
            ]
        ),
        .executableTarget(
            name: "PacePupCLI",
            dependencies: [
                "PacePupTelemetry",
                "PacePupPackKit"
            ]
        ),
        .testTarget(
            name: "PacePupTelemetryTests",
            dependencies: ["PacePupTelemetry"]
        ),
        .testTarget(
            name: "PacePupPackKitTests",
            dependencies: ["PacePupPackKit"]
        ),
        .testTarget(
            name: "PacePupDesktopTests",
            dependencies: ["PacePupDesktop", "PacePupMenuBar"]
        )
    ]
)
