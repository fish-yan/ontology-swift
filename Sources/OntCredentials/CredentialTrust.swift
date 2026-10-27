import OntCore

extension VerifiableCredential {
    /// A whitelist check, separate from signature, dates and chain status.
    public func validateIssuer(allowed identities: [String]) throws {
        let issuer = try CredentialIdentityProjection.split(issuer).id
        try CredentialIssuerTrust.validate(issuer, allowed: identities)
    }
}

extension CredentialJWTClaims {
    public func validateIssuer(allowed identities: [String]) throws {
        try CredentialIssuerTrust.validate(issuer, allowed: identities)
    }
}

extension CredentialJWT {
    public func validateIssuer(allowed identities: [String]) throws {
        guard let payload else { throw CredentialValidationError.missingPayload }
        try payload.validateIssuer(allowed: identities)
    }
}

private enum CredentialIssuerTrust {
    static func validate(_ identity: String, allowed: [String]) throws {
        // Go compares bytes. Swift String's canonical-equivalence comparison
        // must not grant an identity that the whitelist does not contain.
        guard !identity.isEmpty, allowed.contains(where: { $0.utf8.elementsEqual(identity.utf8) }) else {
            throw CredentialValidationError.untrustedIssuer
        }
    }
}
