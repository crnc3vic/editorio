// swift-tools-version: 5.9
// EditorioCoreFFI — Swift Package wrapping the EditorioCore Rust static library
//
// Architecture:
// - CEditorioCore: C target providing the header (module.modulemap + editorio_core.h)
// - EditorioCoreFFI: Swift target with safe wrappers, depends on CEditorioCore
//
// Build Prerequisites:
//   Run `../EditorioCore/build.sh` to produce:
//   - EditorioCore/target/libeditorio_core_universal.a

import Foundation
import PackageDescription

let package = Package(
    name: "EditorioCoreFFI",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "EditorioCoreFFI",
            targets: ["EditorioCoreFFI"]
        ),
    ],
    targets: [
        // C shim target: provides the editorio_core.h header to Swift
        .target(
            name: "CEditorioCore",
            path: "Sources/CEditorioCore",
            publicHeadersPath: "include"
        ),
        // Swift wrapper: safe, idiomatic API
        .target(
            name: "EditorioCoreFFI",
            dependencies: ["CEditorioCore"],
            path: "Sources/EditorioCoreFFI",
            swiftSettings: [],
            linkerSettings: [
                // Path to the Rust static library, derived from this manifest's
                // location so the repo can move without breaking the link step.
                .unsafeFlags([
                    "-L\(URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("EditorioCore/target").path)",
                ]),
                .linkedLibrary("editorio_core_universal"),
                // Luau, the plugin language, is C++.
                .linkedLibrary("c++"),
            ]
        ),
        .testTarget(
            name: "EditorioCoreFFITests",
            dependencies: ["EditorioCoreFFI"],
            path: "Tests"
        ),
    ]
)
