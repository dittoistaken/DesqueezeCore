// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DesqueezeCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DesqueezeCore", targets: ["DesqueezeCore"]),
    ],
    targets: [
        .target(name: "DesqueezeCore"),
        .testTarget(name: "DesqueezeCoreTests", dependencies: ["DesqueezeCore"]),
    ]
)
