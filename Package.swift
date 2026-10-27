// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "ont-sdk",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "OntCore", targets: ["OntCore"]),
        .library(name: "OntCrypto", targets: ["OntCrypto"]),
        .library(name: "OntWallet", targets: ["OntWallet"]),
        .library(name: "OntClient", targets: ["OntClient"]),
        .library(name: "OntContracts", targets: ["OntContracts"]),
        .library(name: "OntCredentials", targets: ["OntCredentials"]),
        .library(name: "OntSDK", targets: ["OntSDK"]),
    ],
    dependencies: [
        .package(url: "https://github.com/attaswift/BigInt.git", exact: "6.0.1"),
        .package(url: "https://github.com/krzyzanowskim/CryptoSwift.git", exact: "1.10.0"),
        .package(url: "https://github.com/21-DOT-DEV/swift-secp256k1.git", exact: "0.23.2"),
    ],
    targets: [
        .target(
            name: "CRIPEMD160", exclude: ["vendor/COPYING", "vendor/UPSTREAM.json"],
            cxxSettings: [.headerSearchPath("vendor"), .define("CRIPEMD160", to: "OntBitcoinRIPEMD160")]),
        .target(
            name: "CSecpBridge",
            dependencies: [.product(name: "libsecp256k1", package: "swift-secp256k1")],
            linkerSettings: [.linkedFramework("Security")]),
        .target(
            name: "OntCore",
            dependencies: [
                "CRIPEMD160",
                .product(name: "BigInt", package: "BigInt"),
                .product(name: "CryptoSwift", package: "CryptoSwift"),
            ]),
        .target(
            name: "OntCrypto",
            dependencies: [
                .product(name: "BigInt", package: "BigInt"),
                "OntCore", "CSecpBridge", .product(name: "CryptoSwift", package: "CryptoSwift"),
                .product(name: "P256K", package: "swift-secp256k1"),
            ], exclude: ["Wordlist/COPYING", "Wordlist/UPSTREAM.json"],
            resources: [.copy("Wordlist/english.txt")]),
        .target(name: "OntWallet", dependencies: ["OntCore", "OntCrypto"]),
        .target(
            name: "OntClient", dependencies: ["OntCore", "OntCrypto", .product(name: "BigInt", package: "BigInt")]),
        .target(
            name: "OntContracts",
            dependencies: ["OntCore", "OntCrypto", "OntClient", .product(name: "BigInt", package: "BigInt")]),
        .target(
            name: "OntCredentials",
            dependencies: [
                "OntCore", "OntCrypto", "OntClient", "OntContracts", .product(name: "BigInt", package: "BigInt"),
            ]),
        .target(
            name: "OntSDK",
            dependencies: ["OntCore", "OntCrypto", "OntWallet", "OntClient", "OntContracts", "OntCredentials"]),
        .target(name: "OntExamples", dependencies: ["OntSDK"], path: "Examples"),
        .testTarget(
            name: "OntMigrationTests",
            dependencies: [
                "OntSDK", "OntCore", "OntCrypto", "OntWallet", "OntClient", "OntContracts",
                .product(name: "BigInt", package: "BigInt"),
                .product(name: "CryptoSwift", package: "CryptoSwift"),
                .product(name: "P256K", package: "swift-secp256k1"),
            ],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6],
    cxxLanguageStandard: .cxx20
)
