import Foundation
import OntCore

public struct CredentialJWTHeader: CredentialJSONModel, Equatable {
    public let algorithm: String
    public let keyID: String
    public let type: String
    public let jsonValue: JSONValue
    public init(algorithm: String = "", keyID: String = "", type: String = "") throws {
        try self.init(jsonValue: .object(["alg": .string(algorithm), "kid": .string(keyID), "typ": .string(type)]))
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try CredentialFields(jsonValue)
        algorithm = try fields.string("alg")
        keyID = try fields.string("kid")
        type = try fields.string("typ")
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue { protocolNode.jsonValue }
    public func protocolEncoded(limits: JSONLimits? = nil) throws -> Data { try protocolNode.encoded(limits: limits) }
    var protocolNode: CredentialJSONNode {
        var object = CredentialObject()
        object.string("alg", algorithm)
        object.string("kid", keyID)
        object.string("typ", type)
        return object.node
    }
}

public struct CredentialJWTVC: CredentialJSONModel, Equatable {
    public let contexts: [String]
    public let types: [String]
    public let issuer: JSONValue?
    public let subject: JSONValue?
    public let status: CredentialStatus?
    public let proof: CredentialProof?
    public let jsonValue: JSONValue
    public init(
        contexts: [String] = [], types: [String] = [], issuer: JSONValue? = nil, subject: JSONValue? = nil,
        status: CredentialStatus? = nil, proof: CredentialProof? = nil
    ) throws {
        try self.init(
            jsonValue: .object([
                "@context": .array(contexts.map(JSONValue.string)), "type": .array(types.map(JSONValue.string)),
                "issuer": issuer ?? .null, "credentialSubject": subject ?? .null,
                "credentialStatus": status?.constructionJSONValue ?? .null,
                "proof": proof?.constructionJSONValue ?? .null,
            ]))
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try CredentialFields(jsonValue)
        contexts = try fields.strings("@context")
        types = try fields.strings("type")
        issuer = try fields.interface("issuer")
        subject = try fields.interface("credentialSubject")
        status = try fields.model("credentialStatus", as: CredentialStatus.self)
        proof = try fields.model("proof", as: CredentialProof.self)
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue { protocolNode.jsonValue }
    public func protocolEncoded(limits: JSONLimits? = nil) throws -> Data { try protocolNode.encoded(limits: limits) }
    var protocolNode: CredentialJSONNode {
        var object = CredentialObject()
        object.strings("@context", contexts)
        object.strings("type", types)
        object.interface("issuer", issuer)
        object.interface("credentialSubject", subject)
        object.model("credentialStatus", status?.protocolNode)
        object.model("proof", proof?.protocolNode)
        return object.node
    }
}

public struct CredentialJWTVP: CredentialJSONModel, Equatable {
    public let contexts: [String]
    public let types: [String]
    public let credentials: [String]
    public let holder: JSONValue?
    public let proof: CredentialProof?
    public let jsonValue: JSONValue
    public init(
        contexts: [String] = [], types: [String] = [], credentials: [String] = [], holder: JSONValue? = nil,
        proof: CredentialProof? = nil
    ) throws {
        try self.init(
            jsonValue: .object([
                "@context": .array(contexts.map(JSONValue.string)), "type": .array(types.map(JSONValue.string)),
                "verifiableCredential": .array(credentials.map(JSONValue.string)), "holder": holder ?? .null,
                "proof": proof?.constructionJSONValue ?? .null,
            ]))
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try CredentialFields(jsonValue)
        contexts = try fields.strings("@context")
        types = try fields.strings("type")
        credentials = try fields.strings("verifiableCredential")
        holder = try fields.interface("holder")
        proof = try fields.model("proof", as: CredentialProof.self)
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue { protocolNode.jsonValue }
    public func protocolEncoded(limits: JSONLimits? = nil) throws -> Data { try protocolNode.encoded(limits: limits) }
    var protocolNode: CredentialJSONNode {
        var object = CredentialObject()
        object.strings("@context", contexts)
        object.strings("type", types)
        object.strings("verifiableCredential", credentials)
        object.interface("holder", holder)
        object.model("proof", proof?.protocolNode)
        return object.node
    }
}

public struct CredentialJWTClaims: CredentialJSONModel, Equatable {
    public let issuer: String
    public let subject: String
    public let audience: JSONValue?
    public let expiration: Int64
    public let notBefore: Int64
    public let issuedAt: Int64
    public let id: String
    public let nonce: String
    public let credential: CredentialJWTVC?
    public let presentation: CredentialJWTVP?
    public let jsonValue: JSONValue
    public init(
        issuer: String = "", subject: String = "", audience: JSONValue? = nil, expiration: Int64 = 0,
        notBefore: Int64 = 0, issuedAt: Int64 = 0, id: String = "", nonce: String = "",
        credential: CredentialJWTVC? = nil, presentation: CredentialJWTVP? = nil
    ) throws {
        try self.init(
            jsonValue: .object([
                "iss": .string(issuer), "sub": .string(subject), "aud": audience ?? .null,
                "exp": .number(JSONNumber(integer: .init(expiration))),
                "nbf": .number(JSONNumber(integer: .init(notBefore))),
                "iat": .number(JSONNumber(integer: .init(issuedAt))), "jti": .string(id), "nonce": .string(nonce),
                "vc": credential?.constructionJSONValue ?? .null, "vp": presentation?.constructionJSONValue ?? .null,
            ]))
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try CredentialFields(jsonValue)
        issuer = try fields.string("iss")
        subject = try fields.string("sub")
        audience = try fields.interface("aud")
        expiration = try fields.integer("exp")
        notBefore = try fields.integer("nbf")
        issuedAt = try fields.integer("iat")
        id = try fields.string("jti")
        nonce = try fields.string("nonce")
        credential = try fields.model("vc", as: CredentialJWTVC.self)
        presentation = try fields.model("vp", as: CredentialJWTVP.self)
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue { protocolNode.jsonValue }
    public func protocolEncoded(limits: JSONLimits? = nil) throws -> Data { try protocolNode.encoded(limits: limits) }
    var protocolNode: CredentialJSONNode {
        var object = CredentialObject()
        object.string("iss", issuer)
        object.string("sub", subject)
        object.interface("aud", audience)
        object.integer("exp", expiration)
        object.integer("nbf", notBefore)
        object.integer("iat", issuedAt)
        object.string("jti", id)
        object.string("nonce", nonce)
        object.model("vc", credential?.protocolNode)
        object.model("vp", presentation?.protocolNode)
        return object.node
    }
}

public struct CredentialJWT: CredentialJSONModel, Equatable {
    public let header: CredentialJWTHeader?
    public let payload: CredentialJWTClaims?
    public let signatureText: String
    public let jsonValue: JSONValue
    public init(header: CredentialJWTHeader? = nil, payload: CredentialJWTClaims? = nil, signatureText: String = "")
        throws
    {
        try self.init(
            jsonValue: .object([
                "header": header?.constructionJSONValue ?? .null, "payload": payload?.constructionJSONValue ?? .null,
                "jws": .string(signatureText),
            ]))
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try CredentialFields(jsonValue)
        header = try fields.model("header", as: CredentialJWTHeader.self)
        payload = try fields.model("payload", as: CredentialJWTClaims.self)
        signatureText = try fields.string("jws")
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue { protocolNode.jsonValue }
    public func protocolEncoded(limits: JSONLimits? = nil) throws -> Data { try protocolNode.encoded(limits: limits) }
    var protocolNode: CredentialJSONNode {
        var object = CredentialObject()
        object.model("header", header?.protocolNode, omitNil: false)
        object.model("payload", payload?.protocolNode, omitNil: false)
        object.string("jws", signatureText, omitEmpty: false)
        return object.node
    }
}

public struct CredentialJWTComponents: CredentialJSONModel, Equatable {
    public let header: CredentialJWTHeader
    public let payload: CredentialJWTClaims
    public let signature: Data?
    public let jsonValue: JSONValue
    public init(header: CredentialJWTHeader, payload: CredentialJWTClaims, signature: Data? = nil) throws {
        try self.init(
            jsonValue: .object([
                "Header": header.constructionJSONValue, "Payload": payload.constructionJSONValue,
                "Signature": signature.map { .string(Base64.encode($0)) } ?? .null,
            ]))
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try CredentialFields(jsonValue)
        header = try fields.valueModel("Header", as: CredentialJWTHeader.self)
        payload = try fields.valueModel("Payload", as: CredentialJWTClaims.self)
        signature = try fields.bytes("Signature")
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue { protocolNode.jsonValue }
    public func protocolEncoded(limits: JSONLimits? = nil) throws -> Data { try protocolNode.encoded(limits: limits) }
    var protocolNode: CredentialJSONNode {
        var object = CredentialObject()
        object.model("Header", header.protocolNode)
        object.model("Payload", payload.protocolNode)
        object.bytes("Signature", signature)
        return object.node
    }
}
