// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FolioEngine",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "FolioEngine", targets: ["FolioEngine"]),
        .executable(name: "folio", targets: ["folio"]),
    ],
    dependencies: [
        .package(path: "../Quire"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        .package(url: "https://github.com/huggingface/AnyLanguageModel", from: "1.4.1", traits: ["MLX"]),
        // Added directly to work around a SwiftPM trait-resolution bug (ALM README).
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", .upToNextMinor(from: "3.32.3")),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "FolioEngine",
            dependencies: [
                .product(name: "Quire", package: "Quire"),
                .product(name: "AnyLanguageModel", package: "AnyLanguageModel"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ]
        ),
        .executableTarget(
            name: "folio",
            dependencies: [
                "FolioEngine",
                .product(name: "Quire", package: "Quire"),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .testTarget(name: "FolioEngineTests", dependencies: ["FolioEngine"]),
    ]
)
