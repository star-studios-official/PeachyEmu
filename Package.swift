// swift-tools-version: 6.0

import PackageDescription

// The iOS app. xtool builds this package into an .app and installs it on a
// device. The portable engine lives in PeachyEngine/ and is a normal SwiftPM
// dependency, so its tests run on any platform without an iOS SDK.
let package = Package(
    name: "PeachyEmu",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        // xtool expects exactly one library product: the app itself.
        .library(name: "PeachyEmu", targets: ["PeachyEmu"]),
    ],
    dependencies: [
        .package(path: "PeachyEngine"),
    ],
    targets: [
        // Pure Metal. No MoltenVK, no Vulkan, no OpenGL.
        .target(
            name: "PeachyRenderer",
            dependencies: [
                .product(name: "PeachyCore", package: "PeachyEngine"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        .target(
            name: "PeachyEmu",
            dependencies: [
                "PeachyRenderer",
                .product(name: "PeachyCore", package: "PeachyEngine"),
                .product(name: "PeachyFiles", package: "PeachyEngine"),
                // MeloNX and lichii arrive as frameworks at run time.
                .product(name: "PeachyCores", package: "PeachyEngine"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
