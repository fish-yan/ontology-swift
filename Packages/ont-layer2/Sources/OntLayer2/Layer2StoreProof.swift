// Range hashing adapts Tendermint IAVL v0.14.0 proof.go/proof_range.go
// (Copyright 2015 Tendermint, Apache-2.0); see ThirdParty/IAVL.
import Foundation
import OntCore

public enum Layer2ProofError: Error, Sendable, Equatable {
    case invalidStructure
    case rootMismatch
    case itemNotFound
    case valueMismatch
}

/// A sibling on a root-to-leaf path, matching IAVL v0.14.0.
public struct IAVLInnerNode: Sendable, Equatable {
    public let height: Int8
    public let size: Int64
    public let version: Int64
    public let left: Data
    public let right: Data

    public init(height: Int8, size: Int64, version: Int64, left: Data = Data(), right: Data = Data()) {
        self.height = height
        self.size = size
        self.version = version
        self.left = left
        self.right = right
    }

    fileprivate func hash(child: Data) -> Data {
        var bytes = AminoHashInput()
        bytes.integer(Int64(height))
        bytes.integer(size)
        bytes.integer(version)
        bytes.blob(left.isEmpty ? child : left)
        bytes.blob(left.isEmpty ? right : child)
        return Hashing.sha256(bytes.data)
    }
}

public struct IAVLLeaf: Sendable, Equatable {
    public let key: Data
    public let valueHash: Data
    public let version: Int64

    public init(key: Data, valueHash: Data, version: Int64) {
        self.key = key
        self.valueHash = valueHash
        self.version = version
    }

    fileprivate var hash: Data {
        var bytes = AminoHashInput()
        bytes.integer(0)
        bytes.integer(1)
        bytes.integer(version)
        bytes.blob(key)
        bytes.blob(valueHash)
        return Hashing.sha256(bytes.data)
    }
}

/// Ontology's binary wrapper around IAVL RangeProof, not the Amino wire format.
/// This immutable value never caches an untrusted root as verified state.
public struct Layer2StoreProof: Sendable, Equatable {
    public let leftPath: [IAVLInnerNode]
    public let innerNodes: [[IAVLInnerNode]]
    public let leaves: [IAVLLeaf]

    public init(leftPath: [IAVLInnerNode], innerNodes: [[IAVLInnerNode]], leaves: [IAVLLeaf]) {
        self.leftPath = leftPath
        self.innerNodes = innerNodes
        self.leaves = leaves
    }

    public init(serialized: Data, limits: DecodingLimits? = nil) throws {
        var reader = try BinaryReader(data: serialized, limits: limits)
        var budget = reader.limits.maximumCollectionCount
        func count(_ reader: inout BinaryReader, minimumBytes: Int) throws -> Int {
            let value = try reader.readInteger(UInt32.self)
            guard UInt64(value) <= UInt64(budget) else { throw EncodingError.limitExceeded }
            guard UInt64(value) <= UInt64(reader.remainingCount / minimumBytes) else {
                throw EncodingError.unexpectedEnd
            }
            budget -= Int(value)
            return Int(value)
        }
        func path(_ reader: inout BinaryReader) throws -> [IAVLInnerNode] {
            let length = try count(&reader, minimumBytes: 19)
            guard length <= 128 else { throw EncodingError.limitExceeded }
            return try (0..<length).map { _ in
                try IAVLInnerNode(
                    height: Int8(bitPattern: reader.readByte()), size: reader.readInteger(Int64.self),
                    version: reader.readInteger(Int64.self), left: reader.readVarBytes(), right: reader.readVarBytes())
            }
        }
        leftPath = try path(&reader)
        let innerCount = try count(&reader, minimumBytes: 4)
        innerNodes = try (0..<innerCount).map { _ in try path(&reader) }
        let leafCount = try count(&reader, minimumBytes: 10)
        leaves = try (0..<leafCount).map { _ in
            try IAVLLeaf(
                key: reader.readVarBytes(), valueHash: reader.readVarBytes(), version: reader.readInteger(Int64.self))
        }
        try reader.requireEnd()
    }

    public func serialized(limits: DecodingLimits? = nil) throws -> Data {
        let limits = try limits ?? DecodingLimits()
        guard leftPath.count <= 128, innerNodes.allSatisfy({ $0.count <= 128 }) else {
            throw EncodingError.limitExceeded
        }
        var budget = limits.maximumCollectionCount
        func charge(_ count: Int) throws {
            guard count <= budget, count <= UInt32.max else { throw EncodingError.limitExceeded }
            budget -= count
        }
        var remainingBytes = limits.maximumInputBytes
        func chargeBytes(_ count: Int) throws {
            guard count <= remainingBytes else { throw EncodingError.limitExceeded }
            remainingBytes -= count
        }
        func chargeBlob(_ data: Data) throws {
            guard data.count <= limits.maximumByteStringBytes else { throw EncodingError.limitExceeded }
            let prefix = data.count < 253 ? 1 : data.count <= UInt16.max ? 3 : data.count <= UInt32.max ? 5 : 9
            try chargeBytes(prefix)
            try chargeBytes(data.count)
        }
        var writer = BinaryWriter()
        func path(_ nodes: [IAVLInnerNode]) throws {
            try charge(nodes.count)
            try chargeBytes(4)
            writer.writeInteger(UInt32(nodes.count))
            for node in nodes {
                guard node.left.count <= limits.maximumByteStringBytes,
                    node.right.count <= limits.maximumByteStringBytes
                else {
                    throw EncodingError.limitExceeded
                }
                try chargeBytes(17)
                try chargeBlob(node.left)
                try chargeBlob(node.right)
                writer.writeByte(UInt8(bitPattern: node.height))
                writer.writeInteger(node.size)
                writer.writeInteger(node.version)
                writer.writeVarBytes(node.left)
                writer.writeVarBytes(node.right)
            }
        }
        try path(leftPath)
        try charge(innerNodes.count)
        try chargeBytes(4)
        writer.writeInteger(UInt32(innerNodes.count))
        for nodes in innerNodes { try path(nodes) }
        try charge(leaves.count)
        try chargeBytes(4)
        writer.writeInteger(UInt32(leaves.count))
        for leaf in leaves {
            guard leaf.key.count <= limits.maximumByteStringBytes, leaf.valueHash.count <= limits.maximumByteStringBytes
            else {
                throw EncodingError.limitExceeded
            }
            try chargeBlob(leaf.key)
            try chargeBlob(leaf.valueHash)
            try chargeBytes(8)
            writer.writeVarBytes(leaf.key)
            writer.writeVarBytes(leaf.valueHash)
            writer.writeInteger(leaf.version)
        }
        guard writer.data.count <= limits.maximumInputBytes else { throw EncodingError.limitExceeded }
        return writer.data
    }

    /// Verifies the entire range structure and one included key/value. The root
    /// must come from the caller's trust anchor, not this response or header alone.
    public func verify(key: Data, value: Data, trustedStateRoot: Data, limits: DecodingLimits? = nil) throws {
        guard trustedStateRoot.count == 32 else { throw Layer2ProofError.rootMismatch }
        _ = try serialized(limits: limits)
        guard !leaves.isEmpty, innerNodes.count == leaves.count - 1 else { throw Layer2ProofError.invalidStructure }
        for (index, leaf) in leaves.enumerated() {
            guard leaf.valueHash.count == 32 else { throw Layer2ProofError.invalidStructure }
            if index > 0, !leaves[index - 1].key.lexicographicallyPrecedes(leaf.key) {
                throw Layer2ProofError.invalidStructure
            }
        }
        for node in leftPath + innerNodes.flatMap({ $0 }) {
            guard (node.left.isEmpty && node.right.count == 32) || (node.right.isEmpty && node.left.count == 32) else {
                throw Layer2ProofError.invalidStructure
            }
        }
        var leafIndex = 0
        var pathIndex = 0
        func compute(_ path: [IAVLInnerNode], depth: Int) throws -> (hash: Data, done: Bool) {
            // Valid IAVL heights fit Int8. Bound malicious recursion independently
            // of the total allocation budget; there is no database/tree migration.
            guard depth <= 128, leafIndex < leaves.count else { throw Layer2ProofError.invalidStructure }
            var hash = leaves[leafIndex].hash
            leafIndex += 1
            for node in path.reversed() { hash = node.hash(child: hash) }
            if leafIndex == leaves.count { return (hash, true) }
            for node in path.reversed() where !node.right.isEmpty {
                guard pathIndex < innerNodes.count else { throw Layer2ProofError.invalidStructure }
                let next = innerNodes[pathIndex]
                pathIndex += 1
                let child = try compute(next, depth: depth + 1)
                guard child.hash == node.right else { throw Layer2ProofError.rootMismatch }
                if child.done { return (hash, true) }
            }
            return (hash, false)
        }
        let result = try compute(leftPath, depth: 0)
        guard result.done, leafIndex == leaves.count, pathIndex == innerNodes.count else {
            throw Layer2ProofError.invalidStructure
        }
        guard result.hash == trustedStateRoot else { throw Layer2ProofError.rootMismatch }
        guard let leaf = leaves.first(where: { $0.key == key }) else { throw Layer2ProofError.itemNotFound }
        guard leaf.valueHash == Hashing.sha256(value) else { throw Layer2ProofError.valueMismatch }
    }
}

/// Go amino.EncodeVarint uses binary.PutVarint (zigzag), not Ontology VarUint.
private struct AminoHashInput {
    var data = Data()
    mutating func unsigned(_ input: UInt64) {
        var value = input
        while value >= 128 {
            data.append(UInt8(truncatingIfNeeded: value) | 128)
            value >>= 7
        }
        data.append(UInt8(value))
    }
    mutating func integer(_ value: Int64) {
        unsigned((UInt64(bitPattern: value) << 1) ^ UInt64(bitPattern: value >> 63))
    }
    mutating func blob(_ bytes: Data) {
        unsigned(UInt64(bytes.count))
        data.append(bytes)
    }
}
