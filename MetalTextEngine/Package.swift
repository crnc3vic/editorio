// swift-tools-version: 5.9
// MetalTextEngine — GPU-accelerated text rendering engine
// Bypasses NSTextView/NSLayoutManager entirely.
// Uses CoreText for shaping/rasterization → Metal glyph atlas → instanced GPU draw calls.

import PackageDescription

let package = Package(
    name: "MetalTextEngine",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MetalTextEngine",
            targets: ["MetalTextEngine"]
        ),
    ],
    targets: [
        .target(
            name: "MetalTextEngine",
            resources: [
                .process("Shaders")
            ]
        ),
        .testTarget(
            name: "MetalTextEngineTests",
            dependencies: ["MetalTextEngine"]
        ),
    ]
)
