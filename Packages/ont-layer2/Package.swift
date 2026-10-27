// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "ont-layer2",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "OntLayer2", targets: ["OntLayer2"])],
    dependencies: [.package(name: "ont-sdk", path: "../..")],
    targets: [
        .target(
            name: "OntLayer2",
            dependencies: [
                .product(name: "OntCore", package: "ont-sdk"), .product(name: "OntClient", package: "ont-sdk"),
                .product(name: "OntCrypto", package: "ont-sdk"), .product(name: "OntSDK", package: "ont-sdk"),
            ]),
        .target(
            name: "OntLayer2Examples",
            dependencies: ["OntLayer2", .product(name: "OntSDK", package: "ont-sdk")], path: "Examples"),
        .testTarget(name: "OntLayer2Tests", dependencies: ["OntLayer2"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v6]
)
