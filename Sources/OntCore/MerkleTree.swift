import Foundation

public enum MerkleTree {
    /// Ontology duplicates the final leaf at each odd level and double-hashes pairs.
    public static func root(of hashes: [Hash256]) -> Hash256 {
        guard !hashes.isEmpty else { return .zero }
        var level = hashes
        while level.count > 1 {
            var next: [Hash256] = []
            next.reserveCapacity((level.count + 1) / 2)
            for index in stride(from: 0, to: level.count, by: 2) {
                let right = index + 1 < level.count ? level[index + 1] : level[index]
                next.append(Hashing.doubleSHA256(level[index].wireBytes + right.wireBytes))
            }
            level = next
        }
        return level[0]
    }
}
