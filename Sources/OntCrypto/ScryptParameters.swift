import BigInt
import CryptoSwift
import Foundation
import OntCore

public struct ScryptLimits: Sendable {
    public let maximumMemoryBytes: Int
    public let maximumWork: Int
    public let maximumDerivedKeyBytes: Int

    public init(
        maximumMemoryBytes: Int = 256 * 1024 * 1024, maximumWork: Int = 1 << 24,
        maximumDerivedKeyBytes: Int = 1024
    ) throws {
        guard maximumMemoryBytes > 0, maximumWork > 0, maximumDerivedKeyBytes >= 32 else {
            throw CryptoError.invalidScryptParameters
        }
        self.maximumMemoryBytes = maximumMemoryBytes
        self.maximumWork = maximumWork
        self.maximumDerivedKeyBytes = maximumDerivedKeyBytes
    }
}

public struct ScryptParameters: Sendable, Equatable, Codable {
    public let n: Int
    public let r: Int
    public let p: Int
    public let derivedKeyLength: Int

    public init(n: Int = 16384, r: Int = 8, p: Int = 8, derivedKeyLength: Int = 64) throws {
        guard n > 1, n & (n - 1) == 0, r > 0, p > 0, derivedKeyLength >= 32,
            n <= Int.max / 128 / r, r <= Int.max / 128 / p,
            BigUInt(r) * BigUInt(p) < BigUInt(1) << 30
        else { throw CryptoError.invalidScryptParameters }
        self.n = n
        self.r = r
        self.p = p
        self.derivedKeyLength = derivedKeyLength
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            n: values.decode(Int.self, forKey: .n), r: values.decode(Int.self, forKey: .r),
            p: values.decode(Int.self, forKey: .p),
            derivedKeyLength: values.decodeIfPresent(Int.self, forKey: .derivedKeyLength) ?? 0)
    }

    public func deriveKey(password: Data, salt: Data, limits: ScryptLimits? = nil) throws -> Data {
        let limits = try limits ?? ScryptLimits()
        let memory = BigUInt(128) * BigUInt(r) * (BigUInt(n) + 2 * BigUInt(p) + 2) + 64
        guard memory <= BigUInt(limits.maximumMemoryBytes),
            BigUInt(n) * BigUInt(r) * BigUInt(p) <= BigUInt(limits.maximumWork),
            derivedKeyLength <= limits.maximumDerivedKeyBytes
        else { throw CryptoError.resourceLimitExceeded }
        guard !salt.isEmpty else { throw CryptoError.invalidScryptParameters }
        return Data(
            try Scrypt(
                password: Array(password), salt: Array(salt), dkLen: derivedKeyLength,
                N: n, r: r, p: p
            ).calculate())
    }

    private enum CodingKeys: String, CodingKey {
        case n, r, p
        case derivedKeyLength = "dkLen"
    }
}
