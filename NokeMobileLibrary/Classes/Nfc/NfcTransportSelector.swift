//
//  NfcTransportSelector.swift
//  NokeMobileLibrary
//
//  Chooses the mailbox transport for a tag: by IC manufacturer code (.auto) or forced.
//

import Foundation

enum NfcChip: Equatable {
    case st25dv
    case ntag5

    /// ISO15693 IC manufacturer codes: 0x02 = STMicroelectronics, 0x04 = NXP.
    static func detect(manufacturerCode: Int) -> NfcChip? {
        switch manufacturerCode {
        case 0x02: return .st25dv
        case 0x04: return .ntag5
        default:   return nil
        }
    }
}

/// Which NFC chip the lock uses. `.auto` picks it from the tag's manufacturer code.
public enum NokeNfcTransport: Equatable {
    case auto
    case st25dv
    case ntag5

    /// Resolves the chip to use. A forced transport always wins; `.auto` needs a known manufacturer code.
    func resolve(manufacturerCode: Int) -> NfcChip? {
        switch self {
        case .auto:   return NfcChip.detect(manufacturerCode: manufacturerCode)
        case .st25dv: return .st25dv
        case .ntag5:  return .ntag5
        }
    }
}

#if canImport(CoreNFC)
import CoreNFC

@available(iOS 13.0, *)
enum NfcTransportFactory {
    static func makeTagIO(for tag: NFCISO15693Tag, transport: NokeNfcTransport = .auto) -> MailboxTagIO? {
        guard let chip = transport.resolve(manufacturerCode: tag.icManufacturerCode) else { return nil }
        switch chip {
        case .st25dv: return ST25DVMailboxTagIO(tag: tag)
        case .ntag5:  return Ntag5MailboxTagIO(tag: tag)
        }
    }
}
#endif
