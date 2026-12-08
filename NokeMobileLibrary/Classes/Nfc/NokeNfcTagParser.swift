//
//  NokeNfcTagParser.swift
//  NokeMobileLibrary
//
//  Resolves the lock MAC from the NDEF data on an Infinite lock's NFC tag.
//

import Foundation

enum NokeNfcMac {
    /// Accepts `AABBCCDDEEFF`, `AA:BB:..`, `AA-BB-..` or a `NOKExx_AABBCCDDEEFF` name. Returns `AA:BB:CC:DD:EE:FF`.
    static func normalize(_ input: String) -> String? {
        var cleaned = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let underscore = cleaned.lastIndex(of: "_") { cleaned = String(cleaned[cleaned.index(after: underscore)...]) }
        cleaned = cleaned.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
        guard cleaned.range(of: "^[0-9A-F]{12}$", options: .regularExpression) != nil else { return nil }
        let chars = Array(cleaned)
        return stride(from: 0, to: 12, by: 2).map { String(chars[$0..<$0 + 2]) }.joined(separator: ":")
    }
}


/// A minimal view of an NDEF record, independent of CoreNFC.
struct NfcNdefRecord {
    /// NDEF type name format; 0x04 = external type.
    let typeNameFormat: UInt8
    let type: Data
    let payload: Data
}

enum NokeNfcTagParser {
    static let externalTypeNameFormat: UInt8 = 0x04
    static let deviceRecordType = "noke.com:device"
    static let supportedFormatVersions: Set<UInt8> = [1]

    /// `noke.com:device` payload: version (1B), device type (2B, big-endian), MAC (6B).
    private static let macOffset = 3
    private static let minPayloadLength = 9

    /// Returns the lock MAC as `AA:BB:CC:DD:EE:FF`, or nil when the tag has no readable lock identity.
    static func mac(from records: [NfcNdefRecord]) -> String? {
        for record in records where isDeviceRecord(record) {
            if let mac = macFromDevicePayload(record.payload) { return mac }
        }
        // Older tags carry the MAC or the NOKE device name as plain text.
        for record in records {
            if let text = String(data: record.payload, encoding: .utf8),
               let mac = NokeNfcMac.normalize(text.filter { !$0.isASCII || $0.asciiValue! >= 0x20 }) {
                return mac
            }
        }
        return nil
    }

    private static func isDeviceRecord(_ record: NfcNdefRecord) -> Bool {
        record.typeNameFormat == externalTypeNameFormat
            && String(data: record.type, encoding: .utf8)?.lowercased() == deviceRecordType
    }

    private static func macFromDevicePayload(_ payload: Data) -> String? {
        let bytes = [UInt8](payload)
        guard bytes.count >= minPayloadLength, supportedFormatVersions.contains(bytes[0]) else { return nil }
        return bytes[macOffset..<macOffset + 6].map { String(format: "%02X", $0) }.joined(separator: ":")
    }
}
