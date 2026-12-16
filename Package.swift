// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MedDeck",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MedDeck", targets: ["MedDeck"]),
    ],
    targets: [
        .target(
            name: "MedDeckCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "MedDeck",
            dependencies: ["MedDeckCore"]
        ),
        .testTarget(
            name: "MedDeckCoreTests",
            dependencies: ["MedDeckCore"]
        ),
    ]
)
