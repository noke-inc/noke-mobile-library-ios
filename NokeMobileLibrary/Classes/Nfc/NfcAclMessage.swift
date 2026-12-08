//
//  NfcAclMessage.swift
//  NokeMobileLibrary
//
//  Builds the ACL message chunks the phone writes to the lock's mailbox (type 0x01).
//
//    Chunk 0:       [0]=type [1]=index [2]=total [3..66]=signature(64) [67]=aclLen [68..]=aclBytes
//    Chunk k (k>0): [0]=type [1]=index [2]=total [3]=aclLen [4..]=aclBytes
//

import Foundation

enum NfcAclMessageError: Error, CustomStringConvertible {
    case emptyAcl
    case aclTooLarge(Int)
    case badSignatureLength(Int)

    var description: String {
        switch self {
        case .emptyAcl:                  return "ACL is empty"
        case .aclTooLarge(let n):        return "ACL too large: \(n) bytes (max \(NfcChunking.maxAclBytes))"
        case .badSignatureLength(let n): return "ACL signature must be \(NfcProtocolSize.signature) bytes, got \(n)"
        }
    }
}

enum NfcAclMessage {

    /// Splits a signed ACL into the ordered mailbox chunks to write (chunk 0 first).
    static func chunks(acl: Data, signature: Data) throws -> [Data] {
        guard !acl.isEmpty else { throw NfcAclMessageError.emptyAcl }
        guard acl.count <= NfcChunking.maxAclBytes else {
            throw NfcAclMessageError.aclTooLarge(acl.count)
        }
        guard signature.count == NfcProtocolSize.signature else {
            throw NfcAclMessageError.badSignatureLength(signature.count)
        }

        let inChunk0 = min(acl.count, NfcChunking.chunk0AclCapacity)
        let remaining = acl.count - inChunk0
        let extraChunks = remaining == 0 ? 0
            : (remaining + NfcChunking.chunkAclCapacity - 1) / NfcChunking.chunkAclCapacity
        let total = UInt8(1 + extraChunks)

        var result: [Data] = []

        var c0 = Data(capacity: NfcChunking.chunk0Overhead + inChunk0)
        c0.append(NfcMessageType.acl.rawValue)
        c0.append(0)
        c0.append(total)
        c0.append(signature)
        c0.append(UInt8(inChunk0))
        c0.append(acl.prefix(inChunk0))
        result.append(c0)

        var offset = inChunk0
        var index = 1
        while offset < acl.count {
            let len = min(acl.count - offset, NfcChunking.chunkAclCapacity)
            var c = Data(capacity: NfcChunking.chunkOverhead + len)
            c.append(NfcMessageType.acl.rawValue)
            c.append(UInt8(index))
            c.append(total)
            c.append(UInt8(len))
            let start = acl.index(acl.startIndex, offsetBy: offset)
            let end = acl.index(start, offsetBy: len)
            c.append(acl[start..<end])
            result.append(c)
            offset += len
            index += 1
        }

        return result
    }
}
