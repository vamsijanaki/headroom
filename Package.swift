// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Headroom",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "Headroom", targets: ["Headroom"]),
        .executable(name: "headroom-cli", targets: ["headroom-cli"]),
        .library(name: "HeadroomCore", targets: ["HeadroomCore"]),
    ],
    targets: [
        .target(
            name: "HeadroomCore",
            path: "Sources/HeadroomCore"
        ),
        .executableTarget(
            name: "Headroom",
            dependencies: ["HeadroomCore"],
            path: "Sources/Headroom"
        ),
        .executableTarget(
            name: "headroom-cli",
            dependencies: ["HeadroomCore"],
            path: "Sources/headroom-cli"
        ),
        .testTarget(
            name: "HeadroomCoreTests",
            dependencies: ["HeadroomCore"],
            path: "Tests/HeadroomCoreTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
