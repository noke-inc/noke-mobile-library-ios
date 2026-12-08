//
//  Ntag5Mailbox.swift
//  NokeMobileLibrary
//
//  NXP NTAG 5 Link pass-through (SRAM) constants. Timing values are working defaults.
//

import Foundation

#if canImport(CoreNFC)
import CoreNFC

@available(iOS 13.0, *)
enum Ntag5Mailbox {
    static let manufacturerCode: UInt8 = 0x04

    static let commandReadConfiguration = 0xC0
    static let commandReadSram = 0xD2
    static let commandWriteSram = 0xD3

    static let statusBlock: UInt8 = 0xA0
    static let configurationBlock: UInt8 = 0xA1
    static let doorbellBlock: UInt8 = 0x20
    static let sramStartBlock: UInt8 = 0x00

    static let configuration1Byte = 1
    static let arbiterModeMask: UInt8 = 0x0C
    static let passThroughMode: UInt8 = 0x08
    static let sramEnabledMask: UInt8 = 0x02

    static let sramDataReadyMask: UInt8 = 0x20
    static let transferDirectionMask: UInt8 = 0x04

    static let blockSize = 4
    static let blockCount = 64
    static let writeFrameBlockCount = 16
    static let readFrameBlockCount = 8
    static let readFrameMaxAttempts = 2
    static let size = blockSize * blockCount

    // The battery-less lock must charge from the phone's field before it opens the mailbox.
    static let mailboxOpenTimeout: TimeInterval = 15.0
    static let directionTimeout: TimeInterval = 3.0

    static let requestFlags: NFCISO15693RequestFlag = [.highDataRate]
    static let doorbell = Data("NOKE".utf8)

    static let timing = NfcMailboxTiming(consumeTimeout: 3.0, responseTimeout: 5.0, pollInterval: 0.05)
}
#endif
