import CryptoSwift
import Foundation
import OntCore
import Security

/// A validated, canonical English BIP39 phrase. Explicit exports contain secrets.
public struct Mnemonic: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let phrase: String
    private let entropy: Data

    public init(phrase: String) throws {
        guard phrase.utf8.count <= 1024 else { throw CryptoError.invalidMnemonic }
        let words = phrase.split(separator: " ", omittingEmptySubsequences: false)
        guard [12, 15, 18, 21, 24].contains(words.count) else { throw CryptoError.invalidMnemonic }
        let lexicon = try Self.lexicon.get()
        var bits: [UInt8] = []
        for word in words {
            guard let index = lexicon.indices[String(word)] else { throw CryptoError.invalidMnemonic }
            bits.append(contentsOf: (0..<11).reversed().map { UInt8((index >> $0) & 1) })
        }
        let size = words.count * 11 * 32 / 33
        var recovered = Data(repeating: 0, count: size / 8)
        for index in 0..<size { recovered[index / 8] |= bits[index] << (7 - index % 8) }
        let checksum = Hashing.sha256(recovered)[0]
        for index in 0..<(size / 32) {
            guard bits[size + index] == (checksum >> (7 - index)) & 1 else {
                throw CryptoError.invalidMnemonic
            }
        }
        self.phrase = phrase
        entropy = recovered
    }

    public init(entropy: Data) throws {
        guard [16, 20, 24, 28, 32].contains(entropy.count) else { throw CryptoError.invalidEntropy }
        let lexicon = try Self.lexicon.get()
        let digest = Hashing.sha256(entropy)
        let bytes = Array(entropy) + [digest[0]]
        let bitCount = entropy.count * 8 + entropy.count / 4
        var words: [String] = []
        for start in stride(from: 0, to: bitCount, by: 11) {
            var index = 0
            for position in start..<(start + 11) {
                index = (index << 1) | Int((bytes[position / 8] >> (7 - position % 8)) & 1)
            }
            words.append(lexicon.words[index])
        }
        phrase = words.joined(separator: " ")
        self.entropy = entropy
    }

    public static func generate(entropyBitCount: Int = 128) throws -> Self {
        guard [128, 160, 192, 224, 256].contains(entropyBitCount) else { throw CryptoError.invalidEntropy }
        var bytes = [UInt8](repeating: 0, count: entropyBitCount / 8)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw CryptoError.backendFailure
        }
        return try Self(entropy: Data(bytes))
    }

    public func exportPhrase() -> String { phrase }
    public func exportEntropy() -> Data { entropy }

    /// Matches Go's raw UTF-8 PBKDF2 behavior, including no Unicode normalization.
    public func exportSeed(passphrase: String = "") throws -> Data {
        try Self.goSeed(phrase: phrase, passphrase: passphrase)
    }

    static func goSeed(phrase: String, passphrase: String = "") throws -> Data {
        Data(
            try PKCS5.PBKDF2(
                password: Array(phrase.utf8), salt: Array(("mnemonic" + passphrase).utf8),
                iterations: 2048, keyLength: 64, variant: .sha2(.sha512)
            ).calculate())
    }

    public var description: String { "Mnemonic(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [:]) }

    private struct Lexicon: Sendable {
        let words: [String]
        let indices: [String: Int]
    }
    private static let lexicon: Result<Lexicon, any Error> = Result {
        guard let url = Bundle.module.url(forResource: "english", withExtension: "txt") else {
            throw CryptoError.backendFailure
        }
        let data = try Data(contentsOf: url)
        guard Hex.encode(Hashing.sha256(data)) == "2f5eed53a4727b4bf8880d8f3f199efc90e58503646d9ff8eff3a2ed3b24dbda",
            let text = String(data: data, encoding: .utf8)
        else { throw CryptoError.backendFailure }
        let words = text.split(separator: "\n").map(String.init)
        guard words.count == 2048, Set(words).count == 2048 else { throw CryptoError.backendFailure }
        return Lexicon(words: words, indices: Dictionary(uniqueKeysWithValues: words.enumerated().map { ($1, $0) }))
    }
}
