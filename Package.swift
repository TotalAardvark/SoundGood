// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SoundGood",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "SoundGoodCore",
            targets: ["SoundGoodCore"]
        ),
        .executable(
            name: "SoundGood",
            targets: ["SoundGood"]
        )
    ],
    targets: [
        .target(
            name: "SoundGoodCore",
            path: "Sources/SoundGoodCore"
        ),
        .executableTarget(
            name: "SoundGood",
            dependencies: ["SoundGoodCore"],
            path: "Sources/SoundGood"
        ),
        .testTarget(
            name: "SoundGoodCoreTests",
            dependencies: ["SoundGoodCore"],
            path: "Tests/SoundGoodCoreTests"
        )
    ]
)
