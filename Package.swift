// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Modo",
    platforms: [.macOS(.v15)],
    targets: [
        // Código compartido: ejecutar el script `modo` y leer la memoria
        .target(name: "ModoKit", path: "Sources/ModoKit"),
        // App de barra de menú para cambiar de modo
        .executableTarget(name: "Modo", dependencies: ["ModoKit"], path: "Sources/Modo"),
    ]
)
