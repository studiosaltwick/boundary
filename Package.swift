// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Boundary",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "boundaryd", targets: ["boundaryd"]),
        .executable(name: "BoundaryApp", targets: ["BoundaryApp"]),
        .executable(name: "boundary-mcp", targets: ["boundary-mcp"]),
    ],
    targets: [
        .target(name: "BoundaryCore"),
        .executableTarget(name: "boundaryd", dependencies: ["BoundaryCore"]),
        .executableTarget(name: "BoundaryApp", dependencies: ["BoundaryCore"]),
        .executableTarget(name: "boundary-mcp", dependencies: ["BoundaryCore"]),
        .testTarget(name: "BoundaryCoreTests", dependencies: ["BoundaryCore"]),
    ],
    swiftLanguageModes: [.v5]
)
