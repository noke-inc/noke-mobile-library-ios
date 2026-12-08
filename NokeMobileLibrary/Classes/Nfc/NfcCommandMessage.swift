//
//  NfcCommandMessage.swift
//  NokeMobileLibrary
//
//  The command the phone signs and writes after the ACL is accepted (type 0x03).
//
//  Payload (17 bytes): [0]=action [1..8]=nonce [9..16]=UNIX timestamp (big-endian, unconfirmed by firmware)
//  Message:            [0]=type(0x03) [1..64]=signature [65]=length(17) [66..]=payload
//

import Foundation

enum NfcCommandError: Error, CustomStringConvertible {
    case badNonceLength(Int)
    case badSignatureLength(Int)

    var description: String {
        switch self {
        case .badNonceLength(let n):     return "Nonce must be \(NfcProtocolSize.nonce) bytes, got \(n)"
        case .badSignatureLength(let n): return "Command signature must be \(NfcProtocolSize.signature) bytes, got \(n)"
        }
    }
}

/// The 17-byte command payload that gets signed.
struct NfcCommand {
    let action: NfcCommandAction
    let nonce: Data
    /// Must come from a trusted source, never the user-changeable phone clock.
    let timestampUnix: UInt64

    func serialize() throws -> Data {
        guard nonce.count == NfcProtocolSize.nonce else {
            throw NfcCommandError.badNonceLength(nonce.count)
        }
        var data = Data(capacity: NfcProtocolSize.commandPayload)
        data.append(action.rawValue)
        data.append(nonce)
        data.append(contentsOf: (0..<8).reversed().map { UInt8((timestampUnix >> (8 * UInt64($0))) & 0xFF) })
        return data
    }
}

enum NfcCommandMessage {

    static func build(command: NfcCommand, signature: Data) throws -> Data {
        guard signature.count == NfcProtocolSize.signature else {
            throw NfcCommandError.badSignatureLength(signature.count)
        }
        let payload = try command.serialize()

        var msg = Data(capacity: 1 + NfcProtocolSize.signature + 1 + payload.count)
        msg.append(NfcMessageType.command.rawValue)
        msg.append(signature)
        msg.append(UInt8(payload.count))
        msg.append(payload)
        return msg
    }
}
