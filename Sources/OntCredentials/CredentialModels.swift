import Foundation
import OntCore

public struct CredentialStatus: CredentialJSONModel, Equatable {
    public let id: String
    public let type: CredentialStatusType
    public let jsonValue: JSONValue
    public init(id: String = "", type: CredentialStatusType = .init(rawValue: "")) throws {
        try self.init(jsonValue: .object(["id": .string(id), "type": .string(type.rawValue)]))
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try CredentialFields(jsonValue)
        id = try fields.string("id")
        type = try CredentialStatusType(rawValue: fields.string("type"))
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue { protocolNode.jsonValue }
    public func protocolEncoded(limits: JSONLimits? = nil) throws -> Data { try protocolNode.encoded(limits: limits) }
    var protocolNode: CredentialJSONNode {
        var object = CredentialObject()
        object.string("id", id, omitEmpty: false)
        object.string("type", type.rawValue, omitEmpty: false)
        return object.node
    }
}

public struct CredentialProof: CredentialJSONModel, Equatable {
    public let signatureType: String
    public let created: String
    public let challenge: String
    public let domain: JSONValue?
    public let purpose: CredentialProofPurpose
    public let verificationMethod: String
    public let signatureHex: String
    public let jws: String
    public let jsonValue: JSONValue
    public init(
        signatureType: String = "", created: String = "", challenge: String = "", domain: JSONValue? = nil,
        purpose: CredentialProofPurpose = .init(rawValue: ""), verificationMethod: String = "",
        signatureHex: String = "", jws: String = ""
    ) throws {
        try self.init(
            jsonValue: .object([
                "type": .string(signatureType), "created": .string(created), "challenge": .string(challenge),
                "domain": domain ?? .null, "proofPurpose": .string(purpose.rawValue),
                "verificationMethod": .string(verificationMethod), "hex": .string(signatureHex), "jws": .string(jws),
            ]))
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try CredentialFields(jsonValue)
        signatureType = try fields.string("type")
        created = try fields.string("created")
        challenge = try fields.string("challenge")
        domain = try fields.interface("domain")
        purpose = try CredentialProofPurpose(rawValue: fields.string("proofPurpose"))
        verificationMethod = try fields.string("verificationMethod")
        signatureHex = try fields.string("hex")
        jws = try fields.string("jws")
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue { protocolNode.jsonValue }
    public func protocolEncoded(limits: JSONLimits? = nil) throws -> Data { try protocolNode.encoded(limits: limits) }
    var protocolNode: CredentialJSONNode { node(removingHex: false) }
    func node(removingHex: Bool) -> CredentialJSONNode {
        var object = CredentialObject()
        object.string("type", signatureType)
        object.string("created", created)
        object.string("challenge", challenge)
        object.interface("domain", domain)
        object.string("proofPurpose", purpose.rawValue)
        object.string("verificationMethod", verificationMethod)
        if !removingHex { object.string("hex", signatureHex) }
        object.string("jws", jws)
        return object.node
    }
}

public struct CredentialSigningRequest: CredentialJSONModel, Equatable {
    public let subject: JSONValue?
    public let ontID: String
    public let proof: CredentialProof?
    public let jsonValue: JSONValue
    public init(subject: JSONValue? = nil, ontID: String = "", proof: CredentialProof? = nil) throws {
        try self.init(
            jsonValue: .object([
                "credentialSubject": subject ?? .null, "ontId": .string(ontID),
                "proof": proof?.constructionJSONValue ?? .null,
            ]))
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try CredentialFields(jsonValue)
        subject = try fields.interface("credentialSubject")
        ontID = try fields.string("ontId")
        proof = try fields.model("proof", as: CredentialProof.self)
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue { protocolNode.jsonValue }
    public func protocolEncoded(limits: JSONLimits? = nil) throws -> Data { try protocolNode.encoded(limits: limits) }
    var protocolNode: CredentialJSONNode { node(removingHex: false) }
    func node(removingHex: Bool) -> CredentialJSONNode {
        var object = CredentialObject()
        object.interface("credentialSubject", subject)
        object.string("ontId", ontID)
        object.model("proof", proof?.node(removingHex: removingHex))
        return object.node
    }
}

public struct VerifiableCredential: CredentialJSONModel, Equatable {
    public let contexts: [String]
    public let id: String
    public let types: [String]
    public let issuer: JSONValue?
    public let issuanceDate: String
    public let expirationDate: String
    public let subject: JSONValue?
    public let status: CredentialStatus?
    public let proof: CredentialProof?
    public let jsonValue: JSONValue
    public init(
        contexts: [String] = [], id: String = "", types: [String] = [], issuer: JSONValue? = nil,
        issuanceDate: String = "", expirationDate: String = "", subject: JSONValue? = nil,
        status: CredentialStatus? = nil, proof: CredentialProof? = nil
    ) throws {
        try self.init(
            jsonValue: .object([
                "@context": .array(contexts.map(JSONValue.string)), "id": .string(id),
                "type": .array(types.map(JSONValue.string)), "issuer": issuer ?? .null,
                "issuanceDate": .string(issuanceDate), "expirationDate": .string(expirationDate),
                "credentialSubject": subject ?? .null, "credentialStatus": status?.constructionJSONValue ?? .null,
                "proof": proof?.constructionJSONValue ?? .null,
            ]))
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try CredentialFields(jsonValue)
        contexts = try fields.strings("@context")
        id = try fields.string("id")
        types = try fields.strings("type")
        issuer = try fields.interface("issuer")
        issuanceDate = try fields.string("issuanceDate")
        expirationDate = try fields.string("expirationDate")
        subject = try fields.interface("credentialSubject")
        status = try fields.model("credentialStatus", as: CredentialStatus.self)
        proof = try fields.model("proof", as: CredentialProof.self)
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue { protocolNode.jsonValue }
    public func protocolEncoded(limits: JSONLimits? = nil) throws -> Data { try protocolNode.encoded(limits: limits) }
    var protocolNode: CredentialJSONNode { node(removingHex: false) }
    func node(removingHex: Bool) -> CredentialJSONNode {
        var object = CredentialObject()
        object.strings("@context", contexts)
        object.string("id", id)
        object.strings("type", types)
        object.interface("issuer", issuer)
        object.string("issuanceDate", issuanceDate)
        object.string("expirationDate", expirationDate)
        object.interface("credentialSubject", subject)
        object.model("credentialStatus", status?.protocolNode)
        object.model("proof", proof?.node(removingHex: removingHex))
        return object.node
    }
}

public struct VerifiablePresentation: CredentialJSONModel, Equatable {
    public let contexts: [String]
    public let id: String
    public let types: [String]
    public let credentials: [VerifiableCredential?]
    public let holder: JSONValue?
    public let proofs: [CredentialProof?]
    public let jsonValue: JSONValue
    public init(
        contexts: [String] = [], id: String = "", types: [String] = [], credentials: [VerifiableCredential?] = [],
        holder: JSONValue? = nil, proofs: [CredentialProof?] = []
    ) throws {
        try self.init(
            jsonValue: .object([
                "@context": .array(contexts.map(JSONValue.string)), "id": .string(id),
                "type": .array(types.map(JSONValue.string)),
                "verifiableCredential": .array(credentials.map { $0?.constructionJSONValue ?? .null }),
                "holder": holder ?? .null,
                "proof": .array(proofs.map { $0?.constructionJSONValue ?? .null }),
            ]))
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try CredentialFields(jsonValue)
        contexts = try fields.strings("@context")
        id = try fields.string("id")
        types = try fields.strings("type")
        credentials = try fields.models("verifiableCredential", as: VerifiableCredential.self)
        holder = try fields.interface("holder")
        proofs = try fields.models("proof", as: CredentialProof.self)
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue { protocolNode.jsonValue }
    public func protocolEncoded(limits: JSONLimits? = nil) throws -> Data { try protocolNode.encoded(limits: limits) }
    var protocolNode: CredentialJSONNode { node(removingHex: false) }
    func node(removingHex: Bool) -> CredentialJSONNode {
        var object = CredentialObject()
        object.strings("@context", contexts)
        object.string("id", id)
        object.strings("type", types)
        object.models("verifiableCredential", credentials.map { $0?.protocolNode })
        object.interface("holder", holder)
        object.models("proof", proofs.map { $0?.node(removingHex: removingHex) })
        return object.node
    }
}

public struct CredentialVerificationKey: CredentialJSONModel, Equatable {
    public let id: String
    public let type: String
    public let publicKeyHex: String
    public let jsonValue: JSONValue
    public init(id: String = "", type: String = "", publicKeyHex: String = "") throws {
        try self.init(
            jsonValue: .object(["id": .string(id), "type": .string(type), "publicKeyHex": .string(publicKeyHex)]))
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try CredentialFields(jsonValue)
        id = try fields.string("id")
        type = try fields.string("type")
        publicKeyHex = try fields.string("publicKeyHex")
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue { protocolNode.jsonValue }
    public func protocolEncoded(limits: JSONLimits? = nil) throws -> Data { try protocolNode.encoded(limits: limits) }
    var protocolNode: CredentialJSONNode {
        var object = CredentialObject()
        object.string("id", id, omitEmpty: false)
        object.string("type", type, omitEmpty: false)
        object.string("publicKeyHex", publicKeyHex, omitEmpty: false)
        return object.node
    }
}

public struct CredentialIdentity: CredentialJSONModel, Equatable {
    public let id: String
    public let jsonValue: JSONValue
    public init(id: String = "") throws {
        try self.init(jsonValue: .object(["id": .string(id)]))
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try CredentialFields(jsonValue)
        id = try fields.string("id")
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue { protocolNode.jsonValue }
    public func protocolEncoded(limits: JSONLimits? = nil) throws -> Data { try protocolNode.encoded(limits: limits) }
    var protocolNode: CredentialJSONNode {
        var object = CredentialObject()
        object.string("id", id, omitEmpty: false)
        return object.node
    }
}
