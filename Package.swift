// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Modo",
    platforms: [.macOS(.v15)],
    targets: [
        // Shared code: run the `modo` script and read memory
        .target(name: "ModoKit", path: "Sources/ModoKit"),
        // Menu bar app to switch modes
        .executableTarget(name: "Modo", dependencies: ["ModoKit"], path: "Sources/Modo"),
    ]
)
