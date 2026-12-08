//
//  ST25DVMailbox.swift
//  NokeMobileLibrary
//
//  ST25DV-specific constants for the mailbox / Fast Transfer Mode.
//  Timing values are working defaults; tune once real MCU latency is measured.
//

import Foundation

#if canImport(CoreNFC)
import CoreNFC

@available(iOS 13.0, *)
enum ST25DVMailbox {

    // CoreNFC inserts the ST IC manufacturer code (0x02) into custom commands itself.
    static let manufacturerCode = 0x02

    // Fast Transfer Mode custom commands.
    static let cmdWriteMessage      = 0xAA
    static let cmdReadMessageLength = 0xAB   // returns length - 1
    static let cmdReadMessage       = 0xAC
    static let cmdReadDynConfig     = 0xAD
    static let cmdWriteDynConfig    = 0xAE

    /// MB_CTRL_Dyn register at RF pointer 0x0D (I2C 0x2006).
    static let mbCtrlDynPointer: UInt8 = 0x0D
    static let flagMailboxEnabled: UInt8 = 0x01   // MB_EN
    static let flagHostPutMsg:     UInt8 = 0x02   // lock wrote a message
    static let flagRfPutMsg:       UInt8 = 0x04   // we wrote a message, not yet read

    static let size = 256
    static let readPointerStart: UInt8 = 0x00

    static let requestFlags: NFCISO15693RequestFlag = [.highDataRate]

    static let timing = NfcMailboxTiming(consumeTimeout: 3.0, responseTimeout: 5.0, pollInterval: 0.05)
}
#endif
