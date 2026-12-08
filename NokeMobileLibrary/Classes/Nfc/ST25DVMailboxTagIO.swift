//
//  ST25DVMailboxTagIO.swift
//  NokeMobileLibrary
//
//  MailboxTagIO over a CoreNFC NFCISO15693Tag using the ST25DV Fast Transfer Mode
//  custom commands. Polling loops dispatch on the main queue.
//

import Foundation

#if canImport(CoreNFC)
import CoreNFC

@available(iOS 13.0, *)
final class ST25DVMailboxTagIO: MailboxTagIO {

    private let tag: NFCISO15693Tag

    var timing: NfcMailboxTiming { ST25DVMailbox.timing }

    init(tag: NFCISO15693Tag) {
        self.tag = tag
    }

    // MARK: - MailboxTagIO

    func enableMailbox(completion: @escaping (Result<Void, Error>) -> Void) {
        let ptr = ST25DVMailbox.mbCtrlDynPointer
        // Disable first to clear any pending message, then re-enable.
        custom(ST25DVMailbox.cmdWriteDynConfig, Data([ptr, 0x00])) { _ in
            self.custom(ST25DVMailbox.cmdWriteDynConfig, Data([ptr, ST25DVMailbox.flagMailboxEnabled])) { result in
                completion(result.map { _ in () })
            }
        }
    }

    func putMessage(_ data: Data, completion: @escaping (Result<Void, Error>) -> Void) {
        guard !data.isEmpty else { completion(.failure(MailboxError.messageEmpty)); return }
        guard data.count <= ST25DVMailbox.size else {
            completion(.failure(MailboxError.messageTooLarge(data.count))); return
        }
        // Write Mailbox Message: [length-1][data...]
        var params = Data([UInt8(data.count - 1)])
        params.append(data)
        custom(ST25DVMailbox.cmdWriteMessage, params) { completion($0.map { _ in () }) }
    }

    func waitUntilConsumed(timeout: TimeInterval, completion: @escaping (Result<Void, Error>) -> Void) {
        let deadline = Date().addingTimeInterval(timeout)
        func poll() {
            readMailboxControl { result in
                switch result {
                case .failure(let error):
                    // The chip can NAK while still committing a large write; keep polling until the deadline.
                    guard Date() < deadline else { completion(.failure(error)); return }
                    self.scheduleNextPoll(poll)
                case .success(let ctrl):
                    if ctrl & ST25DVMailbox.flagRfPutMsg == 0 {
                        completion(.success(()))
                    } else if Date() >= deadline {
                        completion(.failure(MailboxError.timeoutWaitingForConsume))
                    } else {
                        self.scheduleNextPoll(poll)
                    }
                }
            }
        }
        // A large mailbox write can still be committing and rejects an immediate follow-up command.
        scheduleNextPoll(poll)
    }

    func waitForMessage(timeout: TimeInterval, completion: @escaping (Result<Data, Error>) -> Void) {
        let deadline = Date().addingTimeInterval(timeout)
        func poll() {
            readMailboxControl { result in
                switch result {
                case .failure(let error):
                    guard Date() < deadline else { completion(.failure(error)); return }
                    self.scheduleNextPoll(poll)
                case .success(let ctrl):
                    if ctrl & ST25DVMailbox.flagHostPutMsg != 0 {
                        self.readMailboxMessage(completion: completion)
                    } else if Date() >= deadline {
                        completion(.failure(MailboxError.timeoutWaitingForResponse))
                    } else {
                        self.scheduleNextPoll(poll)
                    }
                }
            }
        }
        scheduleNextPoll(poll)
    }

    // MARK: - ST25DV helpers

    private func readMailboxControl(_ completion: @escaping (Result<UInt8, Error>) -> Void) {
        custom(ST25DVMailbox.cmdReadDynConfig, Data([ST25DVMailbox.mbCtrlDynPointer])) { result in
            completion(result.map { $0.first ?? 0 })
        }
    }

    private func readMailboxMessage(completion: @escaping (Result<Data, Error>) -> Void) {
        custom(ST25DVMailbox.cmdReadMessageLength, Data()) { lengthResult in
            switch lengthResult {
            case .failure(let error):
                completion(.failure(error))
            case .success(let lengthData):
                let lenMinus1 = lengthData.first ?? 0
                let count = Int(lenMinus1) + 1
                // Read Mailbox Message: [pointer][nbBytes-1]
                let params = Data([ST25DVMailbox.readPointerStart, lenMinus1])
                self.custom(ST25DVMailbox.cmdReadMessage, params) { bodyResult in
                    switch bodyResult {
                    case .failure(let error):
                        completion(.failure(error))
                    case .success(let body):
                        guard !body.isEmpty else { completion(.failure(MailboxError.emptyResponse)); return }
                        completion(.success(Data(body.prefix(count))))
                    }
                }
            }
        }
    }

    private func custom(_ code: Int, _ params: Data, _ done: @escaping (Result<Data, Error>) -> Void) {
        tag.customCommand(requestFlags: ST25DVMailbox.requestFlags,
                          customCommandCode: code,
                          customRequestParameters: params) { data, error in
            if let error = error { done(.failure(error)) } else { done(.success(data)) }
        }
    }

    private func scheduleNextPoll(_ poll: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + ST25DVMailbox.timing.pollInterval) { poll() }
    }
}
#endif
