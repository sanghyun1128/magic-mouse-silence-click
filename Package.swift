// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MagicMouseSilenceClick",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MagicMouseCore",
            targets: ["MagicMouseCore"]
        ),
        .executable(
            name: "magic-mouse-silence-click",
            targets: ["MagicMouseSilenceClick"]
        )
    ],
    targets: [
        .target(
            name: "MagicMouseCore",
            linkerSettings: [
                .linkedFramework("CoreFoundation"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit")
            ]
        ),
        .executableTarget(
            name: "MagicMouseSilenceClick",
            dependencies: ["MagicMouseCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "MagicMouseCoreTests",
            dependencies: ["MagicMouseCore"]
        )
    ]
)
