// swift-tools-version: 5.9
import PackageDescription

// Primární cesta buildu je ./build.sh (swiftc bez Xcode, vzor Lumichat).
// Tento Package.swift slouží jen pro otevření v Xcode, kdyby byl k dispozici.
let package = Package(
    name: "LocalNest",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "LocalNestCore", path: "Sources/LocalNestCore"),
        .executableTarget(name: "LocalNest", dependencies: ["LocalNestCore"], path: "Sources/LocalNest"),
        .executableTarget(name: "localnest", dependencies: ["LocalNestCore"], path: "Sources/LocalNestCLI"),
        .testTarget(name: "LocalNestTests", dependencies: ["LocalNestCore"], path: "Tests/LocalNestTests"),
    ]
)
