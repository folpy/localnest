// swift-tools-version: 5.9
import PackageDescription

// Primární cesta buildu je ./build.sh (swiftc bez Xcode, vzor Lumichat).
// Tento Package.swift slouží jen pro otevření v Xcode, kdyby byl k dispozici.
let package = Package(
    name: "LocalDev",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "LocalDevCore", path: "Sources/LocalDevCore"),
        .executableTarget(name: "LocalDev", dependencies: ["LocalDevCore"], path: "Sources/LocalDev"),
        .executableTarget(name: "localdev", dependencies: ["LocalDevCore"], path: "Sources/LocalDevCLI"),
        .testTarget(name: "LocalDevTests", dependencies: ["LocalDevCore"], path: "Tests/LocalDevTests"),
    ]
)
