//
//  NfcMailboxCoordinator.swift
//  NokeMobileLibrary
//
//  Drives the full NFC unlock exchange over a MailboxTagIO using the message layer.
//
//  Single attempt:
//    1. enable mailbox
//    2. get the signed ACL and split it into chunks
//    3. write each chunk, waiting until the lock consumes it before the next
//    4. read the ACL Response -> session nonce
//    5. build + sign the command, write it
//    6. read the Command Response -> result
//
//  NfcRetryPolicy decides whether a failed attempt re-runs (same or refreshed ACL) or is
//  terminal, bounded by `maxAttempts`.
//

import Foundation

enum NfcCoordinatorError: Error, CustomStringConvertible {
    case aclRejected(NfcAclResponseCode)

    var description: String {
        switch self {
        case .aclRejected(let c): return "Lock rejected the ACL (code \(c))"
        }
    }
}

final class NfcMailboxCoordinator {

    private let io: MailboxTagIO
    private let aclProvider: NfcAclProvider
    private let signer: NfcCommandSigner
    private let time: NfcTrustedTimeSource
    private let mac: String?
    private let maxAttempts: Int

    private var attempt = 0
    private var forceRefreshAcl = false

    /// Timestamp written into the last signed command, for reporting.
    private(set) var lastCommandTimestampUnix: UInt64?

    /// - Parameter maxAttempts: total attempts including the first (2 = one retry).
    init(io: MailboxTagIO,
         aclProvider: NfcAclProvider,
         signer: NfcCommandSigner,
         time: NfcTrustedTimeSource,
         mac: String?,
         maxAttempts: Int = 2) {
        self.io = io
        self.aclProvider = aclProvider
        self.signer = signer
        self.time = time
        self.mac = mac
        self.maxAttempts = max(1, maxAttempts)
    }

    private enum AttemptOutcome {
        case command(NfcCommandResponse)
        case aclFailure(NfcAclResponseCode)
        case transportError(Error)
    }

    /// Runs the unlock (with retries). Completes with the lock's Command Response, or an error.
    func run(completion: @escaping (Result<NfcCommandResponse, Error>) -> Void) {
        attempt = 0
        forceRefreshAcl = false
        lastCommandTimestampUnix = nil
        loop(completion: completion)
    }

    // MARK: - Retry loop

    private func loop(completion: @escaping (Result<NfcCommandResponse, Error>) -> Void) {
        attempt += 1
        NfcLog.log("attempt \(attempt)/\(maxAttempts)", cat: "Coordinator")
        runAttempt { [weak self] outcome in
            guard let self = self else { return }
            switch outcome {
            case .transportError(let error):
                // Tag errors mid-exchange are usually transient (chip busy, phone drifting out of the field).
                NfcLog.log("transport error: \(error)", cat: "Coordinator")
                self.apply(.retrySameAcl, terminal: .failure(error), completion: completion)
            case .aclFailure(let code):
                self.apply(NfcRetryPolicy.action(forAcl: code),
                           terminal: .failure(NfcCoordinatorError.aclRejected(code)),
                           completion: completion)
            case .command(let response):
                let action: NfcRetryAction = response.isSuccess ? .succeed : NfcRetryPolicy.action(forCommand: response.code)
                self.apply(action, terminal: .success(response), completion: completion)
            }
        }
    }

    private func apply(_ action: NfcRetryAction,
                       terminal: Result<NfcCommandResponse, Error>,
                       completion: @escaping (Result<NfcCommandResponse, Error>) -> Void) {
        switch action {
        case .succeed, .terminal:
            completion(terminal)
        case .retrySameAcl, .refetchAcl:
            guard attempt < maxAttempts else {
                NfcLog.log("max attempts reached", cat: "Coordinator")
                completion(terminal)
                return
            }
            if action == .refetchAcl { forceRefreshAcl = true }
            NfcLog.log("retrying (\(action))", cat: "Coordinator")
            loop(completion: completion)
        }
    }

    // MARK: - Single attempt

    private func runAttempt(completion: @escaping (AttemptOutcome) -> Void) {
        io.enableMailbox { [weak self] result in
            switch result {
            case .failure(let error): completion(.transportError(error))
            case .success:            self?.sendAcl(completion: completion)
            }
        }
    }

    private func sendAcl(completion: @escaping (AttemptOutcome) -> Void) {
        let refresh = forceRefreshAcl
        forceRefreshAcl = false
        aclProvider.signedAcl(forMac: mac, forceRefresh: refresh) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .failure(let error):
                completion(.transportError(error))
            case .success(let signed):
                self.chunkAndSend(signed, completion: completion)
            }
        }
    }

    private func chunkAndSend(_ signed: NfcSignedAcl, completion: @escaping (AttemptOutcome) -> Void) {
        do {
            let chunks = try NfcAclMessage.chunks(acl: signed.acl, signature: signed.signature)
            NfcLog.log("ACL split into \(chunks.count) chunk(s)", cat: "Coordinator")
            writeChunk(chunks, index: 0, completion: completion)
        } catch {
            completion(.transportError(error))
        }
    }

    private func writeChunk(_ chunks: [Data], index: Int, completion: @escaping (AttemptOutcome) -> Void) {
        guard index < chunks.count else {
            readAclResponse(completion: completion)
            return
        }
        NfcLog.log("writing ACL chunk \(index + 1)/\(chunks.count)", cat: "Coordinator")
        io.putMessage(chunks[index]) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .failure(let error):
                completion(.transportError(error))
            case .success:
                self.io.waitUntilConsumed(timeout: self.io.timing.consumeTimeout) { consumed in
                    switch consumed {
                    case .failure(let error): completion(.transportError(error))
                    case .success:            self.writeChunk(chunks, index: index + 1, completion: completion)
                    }
                }
            }
        }
    }

    private func readAclResponse(completion: @escaping (AttemptOutcome) -> Void) {
        io.waitForMessage(timeout: io.timing.responseTimeout) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .failure(let error):
                completion(.transportError(error))
            case .success(let data):
                do {
                    let response = try NfcAclResponse.parse(data)
                    NfcLog.log("ACL response: \(response.describedCode)", cat: "Coordinator")
                    if response.isSuccess {
                        self.sendCommand(nonce: response.nonce, completion: completion)
                    } else {
                        completion(.aclFailure(response.code))
                    }
                } catch {
                    completion(.transportError(error))
                }
            }
        }
    }

    private func sendCommand(nonce: Data, completion: @escaping (AttemptOutcome) -> Void) {
        do {
            let timestamp = try time.currentUnixTime()
            lastCommandTimestampUnix = timestamp
            let command = NfcCommand(action: .unlock, nonce: nonce, timestampUnix: timestamp)
            let signature = try signer.sign(commandPayload: command.serialize())
            let message = try NfcCommandMessage.build(command: command, signature: signature)
            NfcLog.log("command timestamp=\(timestamp) (\(Date(timeIntervalSince1970: TimeInterval(timestamp)))) phone=\(Date()) nonce=\(nonce.map { String(format: "%02X", $0) }.joined())", cat: "Coordinator")
            NfcLog.log("writing signed command", cat: "Coordinator")
            io.putMessage(message) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .failure(let error): completion(.transportError(error))
                case .success:            self.readCommandResponse(completion: completion)
                }
            }
        } catch {
            completion(.transportError(error))
        }
    }

    private func readCommandResponse(completion: @escaping (AttemptOutcome) -> Void) {
        io.waitForMessage(timeout: io.timing.responseTimeout) { result in
            switch result {
            case .failure(let error):
                completion(.transportError(error))
            case .success(let data):
                do {
                    let response = try NfcCommandResponse.parse(data)
                    NfcLog.log("command response: \(response.describedCode)", cat: "Coordinator")
                    completion(.command(response))
                } catch {
                    completion(.transportError(error))
                }
            }
        }
    }
}
