// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BuildKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BuildKit", targets: ["BuildKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/matguitarist/ProcessKit", from: "0.5.0"),
        .package(url: "https://github.com/matguitarist/ArchiveKit", from: "0.4.0"),
        .package(url: "https://github.com/matguitarist/DownloadKit", from: "0.5.0"),
    ],
    targets: [
        .target(
            name: "BuildKit",
            dependencies: ["ProcessKit", "ArchiveKit", "DownloadKit"]
        ),
        .testTarget(
            name: "BuildKitTests",
            dependencies: ["BuildKit"]
        ),
    ]
)
