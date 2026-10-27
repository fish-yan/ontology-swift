import Foundation
import OntCore

extension CredentialJWTHeader {
    public init(proofType: String, verificationMethod: String) throws {
        guard !proofType.isEmpty, !verificationMethod.isEmpty else { throw CredentialError.invalidJWT }
        guard let algorithm = CredentialProtocol.jwtSignTypes[proofType] else {
            throw CredentialError.unsupportedAlgorithm(proofType)
        }
        try self.init(algorithm: algorithm, keyID: verificationMethod, type: CredentialProtocol.jwtHeaderType)
    }
}

extension CredentialJWT {
    /// Ontology's legacy compact form uses standard padded Base64, not Base64URL.
    /// This parses structure only. A decoded token is not a verified credential.
    public init(compact: String, limits: JSONLimits? = nil) throws {
        let limits = try limits ?? JSONLimits()
        guard compact.utf8.count <= limits.maximumBytes else { throw JSONValueError.limitExceeded }
        let parts = compact.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { throw CredentialError.invalidJWT }
        let headerBytes = try Base64.decode(String(parts[0]), maximumCharacters: limits.maximumBytes)
        let payloadBytes = try Base64.decode(String(parts[1]), maximumCharacters: limits.maximumBytes)
        let header = try CredentialJWTHeader(json: headerBytes, limits: limits)
        let payload = try CredentialJWTClaims(json: payloadBytes, limits: limits)
        try self.init(header: header, payload: payload, signatureText: String(parts[2]))
    }
    public func signingData(limits: JSONLimits? = nil) throws -> Data {
        let limits = try limits ?? JSONLimits()
        let header = try (header?.protocolNode ?? .value(.null)).encoded(limits: limits)
        let payload = try (payload?.protocolNode ?? .value(.null)).encoded(limits: limits)
        func base64Length(_ count: Int) throws -> Int {
            let groups = count / 3 + (count % 3 == 0 ? 0 : 1)
            guard groups <= limits.maximumBytes / 4 else { throw JSONValueError.limitExceeded }
            return groups * 4
        }
        let first = try base64Length(header.count)
        let second = try base64Length(payload.count)
        guard limits.maximumBytes > 0, first <= limits.maximumBytes - 1, second <= limits.maximumBytes - first - 1
        else { throw JSONValueError.limitExceeded }
        return Data((Base64.encode(header) + "." + Base64.encode(payload)).utf8)
    }
    public func compactEncoded(limits: JSONLimits? = nil) throws -> String {
        let limits = try limits ?? JSONLimits()
        let message = try signingData(limits: limits)
        guard signatureText.utf8.count <= limits.maximumStringBytes, message.count < limits.maximumBytes,
            signatureText.utf8.count <= limits.maximumBytes - message.count - 1
        else { throw JSONValueError.limitExceeded }
        return String(decoding: message, as: UTF8.self) + "." + signatureText
    }
    public func signatureBytes(maximumCharacters: Int = 1024 * 1024) throws -> Data {
        try Base64.decode(signatureText, maximumCharacters: maximumCharacters)
    }
}
