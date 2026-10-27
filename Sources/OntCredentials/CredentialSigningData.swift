import Foundation
import OntCore

extension CredentialSigningRequest {
    public func signingData(limits: JSONLimits? = nil) throws -> Data {
        guard proof != nil else { throw CredentialError.missingProof }
        return try node(removingHex: true).encoded(limits: limits)
    }
}
extension VerifiableCredential {
    public func signingData(limits: JSONLimits? = nil) throws -> Data {
        guard proof != nil else { throw CredentialError.missingProof }
        return try node(removingHex: true).encoded(limits: limits)
    }
}
extension VerifiablePresentation {
    /// Reproduces Go GenPresentationMsg, which clears all proof hex values.
    /// Go CreatePresentation signs one proof at a time; that preimage is separate.
    public func signingData(limits: JSONLimits? = nil) throws -> Data {
        guard proofs.allSatisfy({ $0 != nil }) else { throw CredentialError.missingProof }
        return try node(removingHex: true).encoded(limits: limits)
    }
    public func signingData(forProofAt index: Int, limits: JSONLimits? = nil) throws -> Data {
        guard proofs.indices.contains(index) else { throw CredentialError.invalidProofIndex }
        guard let proof = proofs[index] else { throw CredentialError.missingProof }
        var object = CredentialObject()
        object.strings("@context", contexts)
        object.string("id", id)
        object.strings("type", types)
        object.models("verifiableCredential", credentials.map { $0?.protocolNode })
        object.interface("holder", holder)
        object.models("proof", [proof.node(removingHex: true)])
        return try object.node.encoded(limits: limits)
    }
}
