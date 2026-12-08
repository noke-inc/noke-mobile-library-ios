//
//  NfcMailboxCoordinatorTests.swift
//  NokeMobileLibraryTests
//

import XCTest
@testable import NokeMobileLibrary

final class NfcMailboxCoordinatorTests: XCTestCase {

    // MARK: - Test doubles

    private final class MockMailbox: MailboxTagIO {
        var timing = NfcMailboxTiming(consumeTimeout: 1, responseTimeout: 1, pollInterval: 0.01)
        var written: [Data] = []
        var enableCount = 0
        /// Scripted results for `waitForMessage`, consumed in order.
        var responses: [Result<Data, Error>] = []
        var failNextPut = false

        func enableMailbox(completion: @escaping (Result<Void, Error>) -> Void) {
            enableCount += 1
            completion(.success(()))
        }
        func putMessage(_ data: Data, completion: @escaping (Result<Void, Error>) -> Void) {
            if failNextPut {
                failNextPut = false
                completion(.failure(MailboxError.transport("tag lost")))
                return
            }
            written.append(data)
            completion(.success(()))
        }
        func waitUntilConsumed(timeout: TimeInterval, completion: @escaping (Result<Void, Error>) -> Void) {
            completion(.success(()))
        }
        func waitForMessage(timeout: TimeInterval, completion: @escaping (Result<Data, Error>) -> Void) {
            completion(responses.isEmpty ? .failure(MailboxError.timeoutWaitingForResponse) : responses.removeFirst())
        }
    }

    private final class MockAclProvider: NfcAclProvider {
        var refreshFlags: [Bool] = []
        var acl = NfcSignedAcl(acl: Data(repeating: 0x11, count: 300), signature: Data(repeating: 0xAB, count: 64))
        func signedAcl(forMac mac: String?, forceRefresh: Bool,
                       completion: @escaping (Result<NfcSignedAcl, Error>) -> Void) {
            refreshFlags.append(forceRefresh)
            completion(.success(acl))
        }
    }

    private struct MockSigner: NfcCommandSigner {
        func sign(commandPayload: Data) throws -> Data { Data(repeating: 0xCD, count: 64) }
    }

    private struct FixedTime: NfcTrustedTimeSource {
        func currentUnixTime() throws -> UInt64 { 1_700_000_000 }
    }

    private let nonce = Data(1...8)
    private func aclResponse(_ code: NfcAclResponseCode) -> Result<Data, Error> {
        .success(Data([NfcMessageType.aclResponse.rawValue, code.rawValue]) + nonce)
    }
    private func commandResponse(_ code: NfcCommandResponseCode) -> Result<Data, Error> {
        .success(Data([NfcMessageType.commandResponse.rawValue, code.rawValue]))
    }

    private func run(_ io: MockMailbox, _ provider: MockAclProvider = MockAclProvider(),
                     maxAttempts: Int = 2) -> Result<NfcCommandResponse, Error> {
        let coordinator = NfcMailboxCoordinator(io: io, aclProvider: provider, signer: MockSigner(),
                                                time: FixedTime(), mac: "AA:BB", maxAttempts: maxAttempts)
        var outcome: Result<NfcCommandResponse, Error>?
        coordinator.run { outcome = $0 }
        return outcome!
    }

    // MARK: - Tests

    func testSuccessfulUnlockWritesAclChunksThenSignedCommand() throws {
        let io = MockMailbox()
        io.responses = [aclResponse(.success), commandResponse(.unlockedSuccessfully)]

        let response = try run(io).get()

        XCTAssertTrue(response.isSuccess)
        // 300-byte ACL = 2 chunks, then the command.
        XCTAssertEqual(io.written.count, 3)
        XCTAssertEqual([UInt8](io.written[0])[0], NfcMessageType.acl.rawValue)
        let command = [UInt8](io.written[2])
        XCTAssertEqual(command[0], NfcMessageType.command.rawValue)
        XCTAssertEqual(Array(command[67..<75]), Array(1...8), "command must echo the nonce from the ACL response")
    }

    func testAclRejectedRefetchesAclAndRetries() throws {
        let io = MockMailbox()
        io.responses = [aclResponse(.aclRejected), aclResponse(.success), commandResponse(.unlockedSuccessfully)]
        let provider = MockAclProvider()

        XCTAssertTrue(try run(io, provider).get().isSuccess)
        XCTAssertEqual(provider.refreshFlags, [false, true])
    }

    func testTerminalAclFailureDoesNotRetry() {
        let io = MockMailbox()
        io.responses = [aclResponse(.macMismatch)]
        let provider = MockAclProvider()

        guard case .failure(let error) = run(io, provider),
              case NfcCoordinatorError.aclRejected(.macMismatch) = error else {
            return XCTFail("expected macMismatch failure")
        }
        XCTAssertEqual(provider.refreshFlags.count, 1)
    }

    func testTransportErrorRetriesSameAclOnce() throws {
        let io = MockMailbox()
        io.failNextPut = true
        io.responses = [aclResponse(.success), commandResponse(.unlockedSuccessfully)]
        let provider = MockAclProvider()

        XCTAssertTrue(try run(io, provider).get().isSuccess)
        XCTAssertEqual(io.enableCount, 2)
        XCTAssertEqual(provider.refreshFlags, [false, false])
    }

    func testStopsAfterMaxAttempts() {
        let io = MockMailbox()
        io.responses = [aclResponse(.success), commandResponse(.jammed), aclResponse(.success), commandResponse(.jammed)]

        guard case .success(let response) = run(io, maxAttempts: 2) else { return XCTFail("expected a command response") }
        XCTAssertEqual(response.code, .jammed)
        XCTAssertEqual(io.enableCount, 2)
    }

    func testTerminalCommandResponseIsReturnedWithoutRetry() {
        let io = MockMailbox()
        io.responses = [aclResponse(.success), commandResponse(.permissionDenied)]

        guard case .success(let response) = run(io) else { return XCTFail("expected a command response") }
        XCTAssertEqual(response.code, .permissionDenied)
        XCTAssertEqual(io.enableCount, 1)
    }

    func testRetryPolicyMapping() {
        XCTAssertEqual(NfcRetryPolicy.action(forCommand: .alreadyUnlocked), .succeed)
        XCTAssertEqual(NfcRetryPolicy.action(forCommand: .aclExpired), .refetchAcl)
        XCTAssertEqual(NfcRetryPolicy.action(forCommand: .cmdIdMismatch), .retrySameAcl)
        XCTAssertEqual(NfcRetryPolicy.action(forCommand: .overlocked), .terminal)
        XCTAssertEqual(NfcRetryPolicy.action(forAcl: .noKey), .terminal)
    }
}

final class NfcTransportSelectorTests: XCTestCase {
    func testAutoDetectsByManufacturerCode() {
        XCTAssertEqual(NokeNfcTransport.auto.resolve(manufacturerCode: 0x02), .st25dv)
        XCTAssertEqual(NokeNfcTransport.auto.resolve(manufacturerCode: 0x04), .ntag5)
        XCTAssertNil(NokeNfcTransport.auto.resolve(manufacturerCode: 0x7F))
    }

    func testForcedTransportOverridesDetection() {
        XCTAssertEqual(NokeNfcTransport.ntag5.resolve(manufacturerCode: 0x02), .ntag5)
        XCTAssertEqual(NokeNfcTransport.st25dv.resolve(manufacturerCode: 0x7F), .st25dv)
    }
}

final class NokeNfcTagParserTests: XCTestCase {
    private func device(_ payload: [UInt8], type: String = "noke.com:device") -> NfcNdefRecord {
        NfcNdefRecord(typeNameFormat: 0x04, type: Data(type.utf8), payload: Data(payload))
    }

    func testParsesBinaryDeviceRecord() {
        let record = device([0x01, 0x33, 0x41, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
        XCTAssertEqual(NokeNfcTagParser.mac(from: [record]), "AA:BB:CC:DD:EE:FF")
    }

    func testIgnoresUnsupportedVersionAndShortPayload() {
        XCTAssertNil(NokeNfcTagParser.mac(from: [device([0x02, 0x33, 0x41, 1, 2, 3, 4, 5, 6])]))
        XCTAssertNil(NokeNfcTagParser.mac(from: [device([0x01, 0x33, 0x41, 1, 2])]))
    }

    func testFallsBackToTextPayload() {
        let text = NfcNdefRecord(typeNameFormat: 0x01, type: Data("T".utf8), payload: Data("NOKEBB_AABBCCDDEEFF".utf8))
        XCTAssertEqual(NokeNfcTagParser.mac(from: [text]), "AA:BB:CC:DD:EE:FF")
    }

    func testNoRecordsGivesNil() {
        XCTAssertNil(NokeNfcTagParser.mac(from: []))
    }
}
