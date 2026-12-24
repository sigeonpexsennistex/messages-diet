// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MessagesDiet",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MessagesDiet", targets: ["MessagesDiet"]),
        .library(name: "MessagesDietCore", targets: ["MessagesDietCore"])
    ],
    targets: [
        .target(
            name: "FileProbe",
            path: "Sources/FileProbe",
            publicHeadersPath: "include"
        ),
        .target(
            name: "MessagesDietCore",
            dependencies: ["FileProbe"],
            path: "Sources/MessagesDietCore"
        ),
        .executableTarget(
            name: "MessagesDiet",
            dependencies: ["MessagesDietCore"],
            path: "Sources/MessagesDiet"
        ),
        .testTarget(
            name: "MessagesDietCoreTests",
            dependencies: ["MessagesDietCore"],
            path: "Tests/MessagesDietCoreTests"
        ),
        .testTarget(
            name: "MessagesDietAppTests",
            dependencies: ["MessagesDiet", "MessagesDietCore"],
            path: "Tests/MessagesDietAppTests"
        )
    ]
)
