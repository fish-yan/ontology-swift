import OntCore

extension VerifiableCredential {
    /// Reshapes a legacy JWS-bearing JSON credential. This does not sign the
    /// resulting JWT or establish that the retained signature authenticates it.
    public func convertedToJWT(limits: JSONLimits? = nil) throws -> CredentialJWT {
        _ = try encoded(limits: limits)
        guard let proof else { throw CredentialError.missingProof }
        guard !proof.jws.isEmpty else { throw CredentialError.invalidJWT }
        let header = try CredentialJWTHeader(
            proofType: proof.signatureType, verificationMethod: proof.verificationMethod)
        let issuer = try CredentialIdentityProjection.split(issuer)
        let subject = try CredentialIdentityProjection.split(subject)
        let issuance = try CredentialUTCDate.parse(issuanceDate)
        let expiration = try expirationDate.isEmpty ? 0 : CredentialUTCDate.parse(expirationDate)
        let vc = try CredentialJWTVC(
            contexts: contexts, types: types, issuer: issuer.object, subject: subject.object, status: status,
            proof: proof.convertedForJWT())
        let claims = try CredentialJWTClaims(
            issuer: issuer.id, subject: subject.id, expiration: expiration, notBefore: issuance, issuedAt: issuance,
            id: id, credential: vc)
        let result = try CredentialJWT(header: header, payload: claims, signatureText: proof.jws)
        _ = try result.compactEncoded(limits: limits)
        return result
    }
}

extension VerifiablePresentation {
    /// Selects a proof explicitly, matching Go JsonPresentation2JWT's argument.
    /// Existing signatures are retained as data; no signer is invoked.
    public func convertedToJWT(using proof: CredentialProof, limits: JSONLimits? = nil) throws -> CredentialJWT {
        _ = try encoded(limits: limits)
        _ = try proof.encoded(limits: limits)
        guard !proof.jws.isEmpty else { throw CredentialError.invalidJWT }
        let header = try CredentialJWTHeader(
            proofType: proof.signatureType, verificationMethod: proof.verificationMethod)
        let holder = try CredentialIdentityProjection.split(holder)
        let tokens = try credentials.map { credential in
            guard let credential else { throw CredentialError.invalidModel }
            return try credential.convertedToJWT(limits: limits).compactEncoded(limits: limits)
        }
        let vp = try CredentialJWTVP(
            contexts: contexts, types: types, credentials: tokens, holder: holder.object, proof: proof.convertedForJWT()
        )
        let claims = try CredentialJWTClaims(
            issuer: holder.id, audience: proof.domain, id: id, nonce: proof.challenge, presentation: vp)
        let result = try CredentialJWT(header: header, payload: claims, signatureText: proof.jws)
        _ = try result.compactEncoded(limits: limits)
        return result
    }
}

extension CredentialJWT {
    public func convertedToJSONCredential(limits: JSONLimits? = nil) throws -> VerifiableCredential {
        _ = try encoded(limits: limits)
        guard let header, let payload else { throw CredentialError.invalidJWT }
        guard let vc = payload.credential else { throw CredentialError.invalidModel }
        guard let proof = vc.proof else { throw CredentialError.missingProof }
        let issuer = try CredentialIdentityProjection.merge(payload.issuer, object: vc.issuer)
        // Go drops sub here. Restore it when present so a string subject or an
        // object id survives JSON -> JWT -> JSON without a float64 round trip.
        let subject =
            try payload.subject.isEmpty
            ? vc.subject : CredentialIdentityProjection.merge(payload.subject, object: vc.subject)
        let result = try VerifiableCredential(
            contexts: vc.contexts, id: payload.id, types: vc.types, issuer: issuer,
            issuanceDate: CredentialUTCDate.format(payload.issuedAt == 0 ? payload.notBefore : payload.issuedAt),
            expirationDate: CredentialUTCDate.format(payload.expiration), subject: subject, status: vc.status,
            proof: proof.convertedForJSON(header: header, claims: payload, signatureText: signatureText))
        _ = try result.protocolEncoded(limits: limits)
        return result
    }

    public func convertedToJSONPresentation(limits: JSONLimits? = nil) throws -> VerifiablePresentation {
        _ = try encoded(limits: limits)
        guard let header, let payload else { throw CredentialError.invalidJWT }
        guard let vp = payload.presentation else { throw CredentialError.invalidModel }
        guard let proof = vp.proof else { throw CredentialError.missingProof }
        let holder = try CredentialIdentityProjection.merge(payload.issuer, object: vp.holder)
        let credentials = try vp.credentials.map {
            try CredentialJWT(compact: $0, limits: limits).convertedToJSONCredential(limits: limits)
        }
        let result = try VerifiablePresentation(
            contexts: vp.contexts, id: payload.id, types: vp.types, credentials: credentials, holder: holder,
            proofs: [proof.convertedForJSON(header: header, claims: payload, signatureText: signatureText)])
        _ = try result.protocolEncoded(limits: limits)
        return result
    }
}

extension CredentialProof {
    fileprivate func convertedForJWT() throws -> Self {
        try Self(
            jsonValue: CredentialFields(jsonValue).replacing([
                "type": .string(""), "verificationMethod": .string(""),
            ]))
    }

    fileprivate func convertedForJSON(header: CredentialJWTHeader, claims: CredentialJWTClaims, signatureText: String)
        throws -> Self
    {
        guard let signatureType = CredentialProtocol.jsonSignTypes[header.algorithm] else {
            throw CredentialError.unsupportedAlgorithm(header.algorithm)
        }
        return try Self(
            jsonValue: CredentialFields(jsonValue).replacing([
                "type": .string(signatureType), "verificationMethod": .string(header.keyID),
                "challenge": .string(claims.nonce), "domain": claims.audience ?? .null, "jws": .string(signatureText),
            ]))
    }
}

enum CredentialIdentityProjection {
    static func split(_ value: JSONValue?) throws -> (object: JSONValue?, id: String) {
        guard let value, value != .null else { return (nil, "") }
        if let id = value.stringValue { return (nil, id) }
        guard var object = value.objectValue else { return (value, "") }
        guard let field = object.removeValue(forKey: "id") else { return (value, "") }
        guard field == .null || field.stringValue != nil else { throw CredentialError.invalidModel }
        return (object.isEmpty ? nil : .object(object), field.stringValue ?? "")
    }

    static func merge(_ id: String, object: JSONValue?) throws -> JSONValue {
        guard object == nil || object == .null || object?.objectValue != nil else { throw CredentialError.invalidModel }
        var fields = object?.objectValue ?? [:]
        fields["id"] = .string(id)
        return fields.count == 1 ? .string(id) : .object(fields)
    }
}
