// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Folio",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "FolioEngine", targets: ["FolioEngine"]),
        .executable(name: "folio", targets: ["folio"]),
    ],
    dependencies: [
        .package(path: "Packages/Quire"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
    ],
    targets: [
        .target(name: "FolioEngine", dependencies: [.product(name: "Quire", package: "Quire")]),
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
