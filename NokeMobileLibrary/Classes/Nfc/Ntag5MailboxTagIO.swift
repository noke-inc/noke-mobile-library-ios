//
//  Ntag5MailboxTagIO.swift
//  NokeMobileLibrary
//
//  MailboxTagIO for the NXP NTAG 5 Link SRAM pass-through mailbox.
//

import Foundation

#if canImport(CoreNFC)
import CoreNFC

@available(iOS 13.0, *)
final class Ntag5MailboxTagIO: MailboxTagIO {

    private let tag: NFCISO15693Tag

    var timing: NfcMailboxTiming { Ntag5Mailbox.timing }

    init(tag: NFCISO15693Tag) {
        self.tag = tag
    }

    // MARK: - MailboxTagIO

    func enableMailbox(completion: @escaping (Result<Void, Error>) -> Void) {
        let code = UInt8(truncatingIfNeeded: tag.icManufacturerCode)
        guard code == Ntag5Mailbox.manufacturerCode else {
            completion(.failure(MailboxError.transport(
                "Expected NXP manufacturer 0x04, got 0x\(String(format: "%02X", code))")))
            return
        }
        NfcLog.log("ringing doorbell at user block 0x20", cat: "NTAG5")
        tag.writeSingleBlock(requestFlags: Ntag5Mailbox.requestFlags,
                             blockNumber: Ntag5Mailbox.doorbellBlock,
                             dataBlock: Ntag5Mailbox.doorbell) { error in
            if let error = error {
                completion(.failure(MailboxError.transport("doorbell write: \(Self.describe(error))")))
                return
            }
            self.waitForPassThroughMode(timeout: Ntag5Mailbox.mailboxOpenTimeout, completion: completion)
        }
    }

    func putMessage(_ data: Data, completion: @escaping (Result<Void, Error>) -> Void) {
        guard !data.isEmpty else { completion(.failure(MailboxError.messageEmpty)); return }
        guard data.count <= Ntag5Mailbox.size else {
            completion(.failure(MailboxError.messageTooLarge(data.count))); return
        }
        var padded = data
        padded.append(Data(repeating: 0, count: Ntag5Mailbox.size - padded.count))
        writeSramFrames(padded, startBlock: Ntag5Mailbox.sramStartBlock, completion: completion)
    }

    func waitUntilConsumed(timeout: TimeInterval, completion: @escaping (Result<Void, Error>) -> Void) {
        poll(timeout: timeout, timeoutError: .timeoutWaitingForConsume,
             isDone: { status in
                // After the final ACL/command message the firmware publishes its response
                // without first returning write ownership.
                status & Ntag5Mailbox.transferDirectionMask != 0 || status & Ntag5Mailbox.sramDataReadyMask != 0
             },
             onDone: { _ in completion(.success(())) },
             onFailure: { completion(.failure($0)) })
    }

    func waitForMessage(timeout: TimeInterval, completion: @escaping (Result<Data, Error>) -> Void) {
        poll(timeout: timeout, timeoutError: .timeoutWaitingForResponse,
             isDone: { status in
                status & Ntag5Mailbox.sramDataReadyMask != 0 && status & Ntag5Mailbox.transferDirectionMask == 0
             },
             onDone: { _ in
                self.readEntireSram { readResult in
                    switch readResult {
                    case .failure(let error):
                        completion(.failure(error))
                    case .success(let response):
                        // Hand SRAM ownership back so the next message can be written.
                        self.poll(timeout: Ntag5Mailbox.directionTimeout, timeoutError: .timeoutWaitingForConsume,
                                  isDone: { $0 & Ntag5Mailbox.transferDirectionMask != 0 },
                                  onDone: { _ in completion(.success(response)) },
                                  onFailure: { completion(.failure($0)) })
                    }
                }
             },
             onFailure: { completion(.failure($0)) })
    }

    // MARK: - Polling

    /// Polls STATUS0 until `isDone` or the deadline. Transient read errors are tolerated until the deadline.
    private func poll(timeout: TimeInterval,
                      timeoutError: MailboxError,
                      isDone: @escaping (UInt8) -> Bool,
                      onDone: @escaping (UInt8) -> Void,
                      onFailure: @escaping (Error) -> Void) {
        let deadline = Date().addingTimeInterval(timeout)
        func step() {
            readStatus { result in
                switch result {
                case .failure(let error):
                    if Date() < deadline { self.scheduleNextPoll(step) } else { onFailure(error) }
                case .success(let status):
                    if isDone(status) {
                        onDone(status)
                    } else if Date() >= deadline {
                        onFailure(timeoutError)
                    } else {
                        self.scheduleNextPoll(step)
                    }
                }
            }
        }
        scheduleNextPoll(step)
    }

    private func waitForPassThroughMode(timeout: TimeInterval,
                                        completion: @escaping (Result<Void, Error>) -> Void) {
        let deadline = Date().addingTimeInterval(timeout)
        func step() {
            custom(Ntag5Mailbox.commandReadConfiguration, Data([Ntag5Mailbox.configurationBlock, 0x00])) { result in
                switch result {
                case .failure(let error):
                    if Date() < deadline {
                        self.scheduleNextPoll(step)
                    } else {
                        completion(.failure(MailboxError.transport("pass-through mode (config read): \(Self.describe(error))")))
                    }
                case .success(let config):
                    guard config.count > Ntag5Mailbox.configuration1Byte else {
                        completion(.failure(MailboxError.transport("NTAG5 CONFIG_1 response was too short")))
                        return
                    }
                    let config1 = config[config.startIndex + Ntag5Mailbox.configuration1Byte]
                    let passThrough = config1 & Ntag5Mailbox.arbiterModeMask == Ntag5Mailbox.passThroughMode
                    let sramEnabled = config1 & Ntag5Mailbox.sramEnabledMask != 0
                    if passThrough && sramEnabled {
                        NfcLog.log("mailbox open (CONFIG_1=0x\(String(format: "%02X", config1)))", cat: "NTAG5")
                        completion(.success(()))
                    } else if Date() >= deadline {
                        completion(.failure(MailboxError.transport(
                            "Timed out waiting for NTAG5 pass-through mode (CONFIG_1=0x\(String(format: "%02X", config1)))")))
                    } else {
                        self.scheduleNextPoll(step)
                    }
                }
            }
        }
        step()
    }

    // MARK: - SRAM

    private func readStatus(_ completion: @escaping (Result<UInt8, Error>) -> Void) {
        custom(Ntag5Mailbox.commandReadConfiguration, Data([Ntag5Mailbox.statusBlock, 0x00])) { result in
            completion(result.flatMap { data in
                guard let status = data.first else {
                    return .failure(MailboxError.transport("NTAG5 STATUS0 response was empty"))
                }
                return .success(status)
            })
        }
    }

    private func writeSramFrames(_ data: Data, startBlock: UInt8,
                                 completion: @escaping (Result<Void, Error>) -> Void) {
        let offset = Int(startBlock) * Ntag5Mailbox.blockSize
        guard offset < data.count else { completion(.success(())); return }

        let blocks = min(Ntag5Mailbox.writeFrameBlockCount, (data.count - offset) / Ntag5Mailbox.blockSize)
        var parameters = Data([startBlock, UInt8(blocks - 1)])
        parameters.append(data.subdata(in: offset..<(offset + blocks * Ntag5Mailbox.blockSize)))

        custom(Ntag5Mailbox.commandWriteSram, parameters) { result in
            switch result {
            case .failure(let error):
                completion(.failure(MailboxError.transport(
                    "write message (SRAM block 0x\(String(format: "%02X", startBlock))): \(Self.describe(error))")))
            case .success:
                self.writeSramFrames(data, startBlock: startBlock + UInt8(blocks), completion: completion)
            }
        }
    }

    private func readEntireSram(completion: @escaping (Result<Data, Error>) -> Void) {
        readSramFrames(startBlock: Ntag5Mailbox.sramStartBlock, accumulated: Data(), frameAttempt: 1,
                       completion: completion)
    }

    private func readSramFrames(startBlock: UInt8, accumulated: Data, frameAttempt: Int,
                                completion: @escaping (Result<Data, Error>) -> Void) {
        guard Int(startBlock) < Ntag5Mailbox.blockCount else {
            completion(accumulated.isEmpty ? .failure(MailboxError.emptyResponse) : .success(accumulated))
            return
        }
        let blocks = min(Ntag5Mailbox.readFrameBlockCount, Ntag5Mailbox.blockCount - Int(startBlock))

        custom(Ntag5Mailbox.commandReadSram, Data([startBlock, UInt8(blocks - 1)])) { result in
            switch result {
            case .failure(let error):
                if frameAttempt < Ntag5Mailbox.readFrameMaxAttempts {
                    self.scheduleNextPoll {
                        self.readSramFrames(startBlock: startBlock, accumulated: accumulated,
                                            frameAttempt: frameAttempt + 1, completion: completion)
                    }
                } else {
                    completion(.failure(MailboxError.transport(
                        "read response (SRAM block 0x\(String(format: "%02X", startBlock))): \(Self.describe(error))")))
                }
            case .success(let frame):
                let expected = blocks * Ntag5Mailbox.blockSize
                guard frame.count == expected else {
                    completion(.failure(MailboxError.transport("NTAG5 SRAM read returned \(frame.count)B; expected \(expected)B")))
                    return
                }
                self.readSramFrames(startBlock: startBlock + UInt8(blocks), accumulated: accumulated + frame,
                                    frameAttempt: 1, completion: completion)
            }
        }
    }

    // MARK: - Helpers

    private func custom(_ code: Int, _ parameters: Data, completion: @escaping (Result<Data, Error>) -> Void) {
        tag.customCommand(requestFlags: Ntag5Mailbox.requestFlags,
                          customCommandCode: code,
                          customRequestParameters: parameters) { data, error in
            if let error = error { completion(.failure(error)) } else { completion(.success(data)) }
        }
    }

    private func scheduleNextPoll(_ poll: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + Ntag5Mailbox.timing.pollInterval, execute: poll)
    }

    /// Includes the chip's ISO15693 response code, which tells "chip busy" from "command rejected".
    private static func describe(_ error: Error) -> String {
        let ns = error as NSError
        var detail = ns.localizedDescription
        if let iso = ns.userInfo["ISO15693TagResponseErrorCode"] as? Int {
            detail += " [ISO15693 error 0x\(String(format: "%02X", iso))]"
        }
        return detail
    }
}
#endif
