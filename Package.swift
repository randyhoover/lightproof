// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-or-later

import PackageDescription

let package = Package(
    name: "Lightproof",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "LightproofCore", targets: ["LightproofCore"]),
        .executable(name: "lightproof", targets: ["lightproof"]),
        // Not "Lightproof", which would be the same file as "lightproof" on most Macs.
        .executable(name: "LightproofApp", targets: ["LightproofApp"]),
    ],
    targets: [
        .target(name: "LightproofCore"),
        .executableTarget(name: "lightproof", dependencies: ["LightproofCore"]),
        .executableTarget(name: "LightproofApp", dependencies: ["LightproofCore"]),
        .testTarget(
            name: "LightproofTests",
            dependencies: ["LightproofCore", "lightproof", "LightproofApp"]),
    ]
)
