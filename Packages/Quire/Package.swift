// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Quire",
    platforms: [.macOS("27.0")],
    products: [.library(name: "Quire", targets: ["Quire"])],
    dependencies: [.package(url: "https://github.com/unum-cloud/usearch", exact: "2.24.0")],
    targets: [
        .target(name: "Quire", dependencies: [.product(name: "USearch", package: "usearch")], resources: [.copy("Resources/Models")]),
        .testTarget(name: "QuireTests", dependencies: ["Quire"], resources: [.copy("Fixtures")]),
    ]
)
