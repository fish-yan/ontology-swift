// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "ont-crypto-extra",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "OntCryptoExtra", targets: ["OntCryptoExtra"])],
    dependencies: [
        .package(name: "ont-sdk", path: "../.."),
        .package(url: "https://github.com/krzyzanowskim/OpenSSL-Package.git", exact: "3.6.5000"),
    ],
    targets: [
        .target(name: "COpenSSLBridge", dependencies: [.product(name: "OpenSSL", package: "OpenSSL-Package")]),
        .target(
            name: "CryptoProbeSupport", dependencies: [.product(name: "OpenSSL", package: "OpenSSL-Package")],
            path: "Tests/CryptoProbeSupport"),
        .target(
            name: "OntCryptoExtra",
            dependencies: [
                "COpenSSLBridge", .product(name: "OntCore", package: "ont-sdk"),
                .product(name: "OntCrypto", package: "ont-sdk"),
                .product(name: "OpenSSL", package: "OpenSSL-Package"),
            ]),
        .target(
            name: "OntCryptoExtraExamples",
            dependencies: ["OntCryptoExtra", .product(name: "OntSDK", package: "ont-sdk")], path: "Examples"),
        .testTarget(
            name: "OntCryptoExtraTests",
            dependencies: [
                "OntCryptoExtra", "CryptoProbeSupport", .product(name: "OntWallet", package: "ont-sdk"),
                .product(name: "OntClient", package: "ont-sdk"),
                .product(name: "OntContracts", package: "ont-sdk"),
                .product(name: "OntCredentials", package: "ont-sdk"),
            ],
            resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v6]
)
