import Foundation

extension PublicKey {
    /// Order-independent multiset comparison, retaining duplicate key counts.
    public static func sameMultiset(_ lhs: [PublicKey], _ rhs: [PublicKey]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var counts: [PublicKey: Int] = [:]
        for key in lhs { counts[key, default: 0] += 1 }
        for key in rhs {
            guard let count = counts[key], count > 0 else { return false }
            counts[key] = count - 1
        }
        return true
    }

    /// Invalid signatures are skipped, as in Go HasAlreadySig. Backend failures
    /// remain errors rather than silently treating an unavailable algorithm as false.
    public func hasValidSignature(for input: SigningInput, among signatures: [Data]) throws -> Bool {
        for bytes in signatures {
            guard let signature = try? Signature(serialized: bytes) else { continue }
            guard descriptor.canSign(with: signature.scheme) else { continue }
            if try verify(signature, for: input) { return true }
        }
        return false
    }
}
