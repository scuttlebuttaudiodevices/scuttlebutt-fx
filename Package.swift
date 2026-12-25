// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SimpleAUHost",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SimpleAUHost", targets: ["SimpleAUHost"])
    ],
    targets: [
        .target(
            name: "CAudioCore",
            path: "Sources/CAudioCore",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Accelerate")
            ]
        ),
        .executableTarget(
            name: "SimpleAUHost",
            dependencies: ["CAudioCore"],
            path: "Sources/SimpleAUHost",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudioKit"),
                .linkedFramework("CoreMIDI"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "SimpleAUHostTests",
            dependencies: ["SimpleAUHost", "CAudioCore"],
            path: "Tests/SimpleAUHostTests"
        )
    ]
)
