//
//  NfcProtocol.swift
//  NokeMobileLibrary
//
//  Infinite (3A) NFC unlock — protocol constants, message types and response codes.
//  Security reuses the ION2 model: ACL + signature in, signed command out.
//

import Foundation

/// Top-level message types written to / read from the mailbox (byte 0 of every message).
enum NfcMessageType: UInt8 {
    case acl             = 0x01   // phone → lock (chunked)
    case aclResponse     = 0x02   // lock → phone
    case command         = 0x03   // phone → lock
    case commandResponse = 0x04   // lock → phone
}

/// Command action byte (byte 0 of the command payload).
enum NfcCommandAction: UInt8 {
    case unlock = 0x00
}

/// Response codes for the ACL Response message (type 0x02).
enum NfcAclResponseCode: UInt8 {
    case success                = 0x00
    case aclParseError          = 0x01
    case aclSignatureParseError = 0x02
    case macMismatch            = 0x03
    case scheduleTimeInvalid    = 0x04
    case aclRejected            = 0x05
    case noKey                  = 0x06
    case unknown                = 0xFF

    init(rawByte: UInt8) { self = NfcAclResponseCode(rawValue: rawByte) ?? .unknown }

    var isSuccess: Bool { self == .success }
}

/// Response codes for the Command Response message (type 0x04).
enum NfcCommandResponseCode: UInt8 {
    case unlockedSuccessfully   = 0x00
    case jammed                 = 0x01
    case alreadyUnlocked        = 0x02
    case permissionDenied       = 0x03
    case overlocked             = 0x04
    case timeInvalid            = 0x05
    case invalidCommand         = 0x06
    case cmdParseError          = 0x07
    case cmdSignatureParseError = 0x08
    case scheduleBlocked        = 0x09
    case aclExpired             = 0x0A
    case cmdIdMismatch          = 0x0B
    case cmdRejected            = 0x0C
    case unknown                = 0xFF

    init(rawByte: UInt8) { self = NfcCommandResponseCode(rawValue: rawByte) ?? .unknown }

    var isSuccess: Bool { self == .unlockedSuccessfully }
}

/// Fixed sizes used across the protocol.
enum NfcProtocolSize {
    static let signature = 64
    static let nonce = 8
    static let timestamp = 8
    /// action(1) + nonce(8) + timestamp(8)
    static let commandPayload = 1 + nonce + timestamp
}

/// Mailbox / chunking parameters.
enum NfcChunking {
    static let mailbox = 256

    /// Largest single write CoreNFC accepts. A full 256-byte mailbox write fails with
    /// NFCError 105 ("Packet length has exceeded the limit"), so chunks stay under this.
    static let maxWrite = 240

    /// type(1) + index(1) + total(1) + signature(64) + length(1)
    static let chunk0Overhead = 3 + NfcProtocolSize.signature + 1
    /// type(1) + index(1) + total(1) + length(1)
    static let chunkOverhead = 4

    static let chunk0AclCapacity = maxWrite - chunk0Overhead
    static let chunkAclCapacity = maxWrite - chunkOverhead
    /// Chunk 0 plus two data chunks.
    static let maxAclBytes = chunk0AclCapacity + chunkAclCapacity * 2
}
