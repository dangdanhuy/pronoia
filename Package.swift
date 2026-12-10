// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PronoiaCore",
    platforms: [.macOS("14.4")],
    products: [.library(name: "PronoiaCore", targets: ["PronoiaCore"])],
    targets: [
        .target(name: "PronoiaCore", swiftSettings: [.swiftLanguageMode(.v6)]),
        .testTarget(name: "PronoiaCoreTests", dependencies: ["PronoiaCore"], swiftSettings: [.swiftLanguageMode(.v6)]),
    ]
)
