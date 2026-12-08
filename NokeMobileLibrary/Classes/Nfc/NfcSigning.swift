//
//  NfcSigning.swift
//  NokeMobileLibrary
//
//  Signs the NFC command payload with the phone key (same key as ION2 BLE).
//

import Foundation
import PhoneKeyCore

protocol NfcCommandSigner {
    /// Returns a 64-byte raw (r||s) signature over the command payload.
    func sign(commandPayload: Data) throws -> Data
}

enum NfcSignatureError: Error {
    case invalidDer
    case invalidLength(Int)
}

/// The phone key signs in DER (~70–72 bytes); NFC needs fixed-length raw r||s.
enum NfcSignatureFormat {

    static func raw64(from signature: Data) throws -> Data {
        if signature.count == NfcProtocolSize.signature { return signature }

        let bytes = [UInt8](signature)
        var i = 0
        guard bytes.count > 8, bytes[i] == 0x30 else { throw NfcSignatureError.invalidDer }
        i += 1
        _ = try readDerLength(bytes, &i)
        let r = try readDerInteger(bytes, &i)
        let s = try readDerInteger(bytes, &i)

        let half = NfcProtocolSize.signature / 2
        guard r.count <= half, s.count <= half else { throw NfcSignatureError.invalidDer }
        return Data(pad(r, to: half) + pad(s, to: half))
    }

    private static func readDerLength(_ b: [UInt8], _ i: inout Int) throws -> Int {
        guard i < b.count else { throw NfcSignatureError.invalidDer }
        let first = b[i]
        i += 1
        if first & 0x80 == 0 { return Int(first) }
        let n = Int(first & 0x7F)
        guard n > 0, n <= 2, i + n <= b.count else { throw NfcSignatureError.invalidDer }
        var len = 0
        for _ in 0..<n { len = (len << 8) | Int(b[i]); i += 1 }
        return len
    }

    private static func readDerInteger(_ b: [UInt8], _ i: inout Int) throws -> [UInt8] {
        guard i < b.count, b[i] == 0x02 else { throw NfcSignatureError.invalidDer }
        i += 1
        let len = try readDerLength(b, &i)
        guard len > 0, i + len <= b.count else { throw NfcSignatureError.invalidDer }
        var value = Array(b[i..<(i + len)])
        i += len
        while value.count > 1, value[0] == 0 { value.removeFirst() }
        return value
    }

    private static func pad(_ v: [UInt8], to length: Int) -> [UInt8] {
        [UInt8](repeating: 0, count: length - v.count) + v
    }
}

/// Signs with the ION2 phone key stored under the PhoneKeyCore keychain service
/// (the one used by provisioning), then converts DER to raw 64 bytes.
struct Ion2CommandSigner: NfcCommandSigner {
    let userId: String
    let deviceId: String?
    let serviceName: String

    init(userId: String, deviceId: String?, serviceName: String = "com.noke.PhoneKeyCore") {
        self.userId = userId
        self.deviceId = deviceId
        self.serviceName = serviceName
    }

    func sign(commandPayload: Data) throws -> Data {
        let manager = PhoneKeyManager(serviceName: serviceName, provider: nil)
        let der = try manager.sign(commandPayload, userId: userId, deviceID: deviceId.map { Data($0.utf8) })
        return try NfcSignatureFormat.raw64(from: der)
    }
}
