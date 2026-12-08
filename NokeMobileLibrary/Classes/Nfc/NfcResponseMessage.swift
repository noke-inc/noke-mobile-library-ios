//
//  NfcResponseMessage.swift
//  NokeMobileLibrary
//
//  Parses the lock's responses read from the mailbox.
//
//  ACL Response (0x02):     [0]=type [1]=code [2..9]=nonce (CMD ID)
//  Command Response (0x04): [0]=type [1]=code
//

import Foundation

enum NfcResponseError: Error, CustomStringConvertible {
    case tooShort(expected: Int, got: Int)
    case wrongType(expected: NfcMessageType, got: UInt8)

    var description: String {
        switch self {
        case .tooShort(let e, let g):  return "Response too short: expected \(e) bytes, got \(g)"
        case .wrongType(let e, let g): return "Wrong message type: expected \(String(format: "0x%02X", e.rawValue)), got \(String(format: "0x%02X", g))"
        }
    }
}

struct NfcAclResponse {
    let code: NfcAclResponseCode
    /// Code byte as sent by the lock; unrecognised values collapse to `.unknown` in `code`.
    let rawCode: UInt8
    let nonce: Data

    var isSuccess: Bool { code.isSuccess }
    var describedCode: String { "\(code) (0x\(String(format: "%02X", rawCode)))" }

    static func parse(_ data: Data) throws -> NfcAclResponse {
        let minLen = 2 + NfcProtocolSize.nonce
        guard data.count >= minLen else {
            throw NfcResponseError.tooShort(expected: minLen, got: data.count)
        }
        let bytes = [UInt8](data)
        guard bytes[0] == NfcMessageType.aclResponse.rawValue else {
            throw NfcResponseError.wrongType(expected: .aclResponse, got: bytes[0])
        }
        return NfcAclResponse(code: NfcAclResponseCode(rawByte: bytes[1]),
                              rawCode: bytes[1],
                              nonce: Data(bytes[2..<(2 + NfcProtocolSize.nonce)]))
    }
}

struct NfcCommandResponse {
    let code: NfcCommandResponseCode
    let rawCode: UInt8

    var isSuccess: Bool { code.isSuccess }
    var describedCode: String { "\(code) (0x\(String(format: "%02X", rawCode)))" }

    static func parse(_ data: Data) throws -> NfcCommandResponse {
        guard data.count >= 2 else {
            throw NfcResponseError.tooShort(expected: 2, got: data.count)
        }
        let bytes = [UInt8](data)
        guard bytes[0] == NfcMessageType.commandResponse.rawValue else {
            throw NfcResponseError.wrongType(expected: .commandResponse, got: bytes[0])
        }
        return NfcCommandResponse(code: NfcCommandResponseCode(rawByte: bytes[1]), rawCode: bytes[1])
    }
}
