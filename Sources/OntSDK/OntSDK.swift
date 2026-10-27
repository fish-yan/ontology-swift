@_exported import OntClient
@_exported import OntContracts
// The umbrella product exposes the same value types as its component modules.
@_exported import OntCore
@_exported import OntCredentials
@_exported import OntCrypto
@_exported import OntWallet

/// The immutable upstream revision used by migration tools and fixtures.
public enum OntBaseline {
    public static let goSDKRevision = "7be3a87f67896f1f18a0c404107896d244d00f4a"
    public static let protocolVersion = "v1.18.0-go-sdk"
}
