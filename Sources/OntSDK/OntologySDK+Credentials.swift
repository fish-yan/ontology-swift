import OntCore
import OntCredentials
import OntCrypto

extension OntologySDK {
    /// An immutable service scoped to an explicitly trusted record contract.
    /// Creating or reconfiguring it performs no network access or storage writes.
    public func credentials(
        at recordContract: Address, context: CryptoContext = CryptoContext(), limits: JSONLimits? = nil,
        clock: any CredentialClock = SystemCredentialClock(),
        identifiers: any CredentialIdentifierGenerator = UUIDCredentialIdentifierGenerator()
    ) throws -> CredentialService {
        try CredentialService(
            node: node, recordContract: recordContract, context: context, clock: clock,
            identifiers: identifiers, limits: limits, parameterLimits: parameterLimits)
    }
}
