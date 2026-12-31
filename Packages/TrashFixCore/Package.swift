// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TrashFixCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "TrashFixCore", targets: ["TrashFixCore"])],
    targets: [
        .target(name: "TrashFixCore"),
        .testTarget(name: "TrashFixCoreTests", dependencies: ["TrashFixCore"]),
    ]
)
