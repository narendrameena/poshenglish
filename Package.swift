// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PoshEnglish",
    defaultLocalization: "en-GB",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PoshEnglishCore", targets: ["PoshEnglishCore"]),
        .executable(name: "PoshEnglish", targets: ["PoshEnglish"]),
        .executable(name: "PoshEnglishCoreCheck", targets: ["PoshEnglishCoreCheck"])
    ],
    targets: [
        .target(name: "PoshEnglishCore"),
        .executableTarget(
            name: "PoshEnglish",
            dependencies: ["PoshEnglishCore"],
            exclude: ["AppMetadata"],
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "PoshEnglishCoreCheck",
            dependencies: ["PoshEnglishCore"]
        )
    ]
)
