// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "BibCore",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "BibCore", targets: ["BibCore"]),
    ],
    targets: [
        .target(name: "BibCore", path: "Sources/BibCore", resources: [.process("Resources")]),
        .testTarget(
            name: "BibCoreTests",
            dependencies: ["BibCore"],
            path: "Tests/BibCoreTests",
            resources: [.copy("Fixtures")]
        ),
    ]
)
