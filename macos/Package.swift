// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Vesper",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "VesperCore", targets: ["VesperCore"]),
        .executable(name: "Vesper", targets: ["Vesper"])
    ],
    targets: [
        .target(
            name: "VesperCore",
            path: "Sources/VesperCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("MediaPlayer"),
                .linkedFramework("Security")
            ]
        ),
        .executableTarget(
            name: "Vesper",
            dependencies: ["VesperCore"],
            path: "Sources/Vesper",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AVKit")
            ]
        ),
        .testTarget(
            name: "VesperCoreTests",
            dependencies: ["VesperCore"],
            path: "Tests/VesperCoreTests"
        )
    ],
    swiftLanguageModes: [.v6]
)
