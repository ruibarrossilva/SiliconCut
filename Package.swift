// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SiliconCut",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SiliconCutCore", targets: ["SiliconCutCore"]),
        .library(name: "SiliconCutEngine", targets: ["SiliconCutEngine"]),
        .executable(name: "SiliconCut", targets: ["SiliconCutApp"])
    ],
    targets: [
        .target(
            name: "SiliconCutCore",
            path: "Sources/SiliconCutCore"
        ),
        .target(
            name: "SiliconCutEngine",
            dependencies: ["SiliconCutCore"],
            path: "Sources/SiliconCutEngine",
            resources: [
                .copy("Metal/Shaders.metal")
            ],
            linkerSettings: [
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AVFAudio"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Accelerate"),
                .linkedFramework("Network"),
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "SiliconCutApp",
            dependencies: ["SiliconCutCore", "SiliconCutEngine"],
            path: "Sources/SiliconCutApp"
        ),
        .testTarget(
            name: "SiliconCutCoreTests",
            dependencies: ["SiliconCutCore"],
            path: "Tests/SiliconCutCoreTests"
        )
    ]
)
