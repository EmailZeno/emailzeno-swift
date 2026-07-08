// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "EmailZeno",
    platforms: [
        .macOS(.v12),
        .iOS(.v15),
        .tvOS(.v15),
        .watchOS(.v8),
    ],
    products: [
        .library(name: "EmailZeno", targets: ["EmailZeno"])
    ],
    targets: [
        .target(
            name: "EmailZeno",
            path: "Sources/EmailZeno"
        ),
        .testTarget(
            name: "EmailZenoTests",
            dependencies: ["EmailZeno"],
            path: "Tests/EmailZenoTests"
        ),
    ]
)
