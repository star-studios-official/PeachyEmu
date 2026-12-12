// swift-tools-version: 6.0

import PackageDescription

// The portable part of PeachyEmu. Nothing here imports UIKit, Metal or any
// Apple-only framework, so it builds and runs its tests on Linux, macOS and iOS.
let package = Package(
    name: "PeachyEngine",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "PeachyCore", targets: ["PeachyCore"]),
        .library(name: "PeachyFiles", targets: ["PeachyFiles"]),
        .library(name: "PeachyCores", targets: ["PeachyCores"]),
    ],
    targets: [
        // Contracts: the console families, a game entry, the keys, the GPU
        // command stream and the EmulatorCore protocol a real core implements.
        .target(name: "PeachyCore"),

        // Container readers for NSP (PFS0), XCI (HFS0), NUP and prod.keys.
        .target(name: "PeachyFiles", dependencies: ["PeachyCore"]),

        // The bridge to a real emulator core, loaded at run time: MeloNX
        // (Ryujinx) for Switch 1 and lichii for Switch 2.
        .target(name: "PeachyCores", dependencies: ["PeachyCore"]),

        .testTarget(name: "PeachyFilesTests", dependencies: ["PeachyFiles"]),
        .testTarget(name: "PeachyCoresTests", dependencies: ["PeachyCores"]),
        .testTarget(name: "PeachyCoreTests", dependencies: ["PeachyCore"]),
    ]
)
