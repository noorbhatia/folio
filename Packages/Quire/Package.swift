// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Quire",
    platforms: [.macOS("27.0")],
    products: [.library(name: "Quire", targets: ["Quire"])],
    targets: [
        .target(name: "Quire", resources: [.copy("Resources/Models")]),
        .testTarget(name: "QuireTests", dependencies: ["Quire"], resources: [.copy("Fixtures")]),
    ]
)
