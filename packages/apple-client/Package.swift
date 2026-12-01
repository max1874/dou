// swift-tools-version: 6.2
import PackageDescription

// What the macOS and iPhone apps share: talking to Dou's service (docs/apps.md) and keeping its conversation current.
let package = Package(
    name: "DouKit",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [.library(name: "DouKit", targets: ["DouKit"])],
    targets: [
        .target(name: "DouKit"),
        .testTarget(name: "DouKitTests", dependencies: ["DouKit"]),
    ]
)
