//
//  NfcProtocolTests.swift
//  NokeMobileLibraryTests
//

import XCTest
@testable import NokeMobileLibrary

final class NfcProtocolTests: XCTestCase {

    private let signature = Data(repeating: 0xAB, count: 64)

    // MARK: - ACL chunking

    func testSmallAclFitsInOneChunk() throws {
        let acl = Data(repeating: 0x11, count: 100)
        let chunks = try NfcAclMessage.chunks(acl: acl, signature: signature)

        XCTAssertEqual(chunks.count, 1)
        let c0 = [UInt8](chunks[0])
        XCTAssertEqual(c0[0], NfcMessageType.acl.rawValue)
        XCTAssertEqual(c0[1], 0)
        XCTAssertEqual(c0[2], 1)
        XCTAssertEqual(Data(c0[3..<67]), signature)
        XCTAssertEqual(c0[67], 100)
        XCTAssertEqual(c0.count, NfcChunking.chunk0Overhead + 100)
    }

    func testLargeAclIsSplitAndNeverExceedsMaxWrite() throws {
        let acl = Data((0..<500).map { UInt8($0 & 0xFF) })
        let chunks = try NfcAclMessage.chunks(acl: acl, signature: signature)

        XCTAssertEqual(chunks.count, 3)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= NfcChunking.maxWrite })
        XCTAssertTrue(chunks.allSatisfy { [UInt8]($0)[2] == 3 })

        var rebuilt = Data([UInt8](chunks[0])[68...])
        for (i, chunk) in chunks.dropFirst().enumerated() {
            let b = [UInt8](chunk)
            XCTAssertEqual(b[1], UInt8(i + 1))
            rebuilt.append(contentsOf: b[4..<(4 + Int(b[3]))])
        }
        XCTAssertEqual(rebuilt, acl)
    }

    func testAclValidation() {
        XCTAssertThrowsError(try NfcAclMessage.chunks(acl: Data(), signature: signature))
        XCTAssertThrowsError(try NfcAclMessage.chunks(acl: Data(count: NfcChunking.maxAclBytes + 1), signature: signature))
        XCTAssertThrowsError(try NfcAclMessage.chunks(acl: Data(count: 10), signature: Data(count: 63)))
    }

    // MARK: - Command

    func testCommandMessageLayout() throws {
        let nonce = Data(1...8)
        let command = NfcCommand(action: .unlock, nonce: nonce, timestampUnix: 0x0102030405060708)
        let msg = [UInt8](try NfcCommandMessage.build(command: command, signature: signature))

        XCTAssertEqual(msg.count, 83)
        XCTAssertEqual(msg[0], NfcMessageType.command.rawValue)
        XCTAssertEqual(msg[65], 17)
        XCTAssertEqual(msg[66], NfcCommandAction.unlock.rawValue)
        XCTAssertEqual(Array(msg[67..<75]), Array(1...8))
        XCTAssertEqual(Array(msg[75..<83]), [1, 2, 3, 4, 5, 6, 7, 8])
    }

    func testCommandRejectsBadNonce() {
        let command = NfcCommand(action: .unlock, nonce: Data(count: 7), timestampUnix: 1)
        XCTAssertThrowsError(try command.serialize())
    }

    // MARK: - Responses

    func testAclResponseParsing() throws {
        let data = Data([0x02, 0x05] + Array(1...8))
        let response = try NfcAclResponse.parse(data)
        XCTAssertEqual(response.code, .aclRejected)
        XCTAssertEqual(response.nonce, Data(1...8))
        XCTAssertFalse(response.isSuccess)
    }

    func testUnknownResponseCodeKeepsRawByte() throws {
        let response = try NfcCommandResponse.parse(Data([0x04, 0x77]))
        XCTAssertEqual(response.code, .unknown)
        XCTAssertEqual(response.rawCode, 0x77)
    }

    func testResponseValidation() {
        XCTAssertThrowsError(try NfcAclResponse.parse(Data([0x02, 0x00])))
        XCTAssertThrowsError(try NfcAclResponse.parse(Data([0x04, 0x00] + Array(1...8))))
        XCTAssertThrowsError(try NfcCommandResponse.parse(Data([0x02, 0x00])))
    }

    // MARK: - Signature format

    func testDerSignatureIsConvertedToRaw64() throws {
        let r = [UInt8](repeating: 0x01, count: 32)
        let s = [UInt8](repeating: 0x02, count: 31)
        // r has high bit clear (no pad); s is 31 bytes and needs left padding.
        let der = Data([0x30, UInt8(2 + 32 + 2 + 31), 0x02, 32] + r + [0x02, 31] + s)

        let raw = try NfcSignatureFormat.raw64(from: der)
        XCTAssertEqual(raw.count, 64)
        XCTAssertEqual(Array(raw[0..<32]), r)
        XCTAssertEqual(Array(raw[32..<64]), [0] + s)
    }

    func testDerSignatureStripsLeadingZeroPad() throws {
        let r = [UInt8(0x80)] + [UInt8](repeating: 0x01, count: 31)
        let s = [UInt8(0x81)] + [UInt8](repeating: 0x02, count: 31)
        let der = Data([0x30, 70, 0x02, 33, 0x00] + r + [0x02, 33, 0x00] + s)

        let raw = try NfcSignatureFormat.raw64(from: der)
        XCTAssertEqual(Array(raw[0..<32]), r)
        XCTAssertEqual(Array(raw[32..<64]), s)
    }

    func testRawSignaturePassesThroughAndGarbageThrows() throws {
        let raw = Data(repeating: 0x07, count: 64)
        XCTAssertEqual(try NfcSignatureFormat.raw64(from: raw), raw)
        XCTAssertThrowsError(try NfcSignatureFormat.raw64(from: Data([0x01, 0x02, 0x03])))
    }

    // MARK: - Trusted time

    func testAnchoredTimeUsesMonotonicElapsed() throws {
        let time = AclAnchoredTrustedTime(issuedAtUnix: 1_000, storedAtUnix: 5_000,
                                          storedMonotonic: 100,
                                          monotonicNow: { 160 }, wallNowUnix: { 99_999 })
        XCTAssertEqual(try time.currentUnixTime(), 1_060)
    }

    func testAnchoredTimeFallsBackToWallClockAfterReboot() throws {
        let time = AclAnchoredTrustedTime(issuedAtUnix: 1_000, storedAtUnix: 5_000,
                                          storedMonotonic: 100,
                                          monotonicNow: { 10 }, wallNowUnix: { 5_030 })
        XCTAssertEqual(try time.currentUnixTime(), 1_030)
    }

    func testAnchoredTimeRejectsNegativeElapsedAndMissingIssuedAt() {
        let backwards = AclAnchoredTrustedTime(issuedAtUnix: 1_000, storedAtUnix: 5_000,
                                               storedMonotonic: nil, wallNowUnix: { 4_000 })
        XCTAssertThrowsError(try backwards.currentUnixTime())

        let missing = AclAnchoredTrustedTime(issuedAtUnix: 0, storedAtUnix: 5_000, storedMonotonic: 1)
        XCTAssertThrowsError(try missing.currentUnixTime())
    }
}
