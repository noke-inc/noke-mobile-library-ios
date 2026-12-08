//
//  MailboxTagIO.swift
//  NokeMobileLibrary
//
//  Transport abstraction for the lock's NFC mailbox. The coordinator runs the same
//  exchange over any chip that implements these primitives (ST25DV, NTAG5).
//
//  Half-duplex handshake: the phone writes a message, the lock MCU consumes it and
//  writes its response, and the phone polls the chip to observe both events.
//

import Foundation

enum MailboxError: Error, CustomStringConvertible, LocalizedError {
    case messageEmpty
    case messageTooLarge(Int)
    case timeoutWaitingForConsume
    case timeoutWaitingForResponse
    case emptyResponse
    case transport(String)

    var description: String {
        switch self {
        case .messageEmpty:              return "Mailbox message is empty"
        case .messageTooLarge(let n):    return "Mailbox message too large: \(n) bytes"
        case .timeoutWaitingForConsume:  return "Timed out waiting for the lock to read the message"
        case .timeoutWaitingForResponse: return "Timed out waiting for the lock's response"
        case .emptyResponse:             return "Lock returned an empty mailbox message"
        case .transport(let m):          return "Mailbox transport error: \(m)"
        }
    }

    var errorDescription: String? { description }
}

/// Per-chip timing; each chip has its own latency, so the coordinator reads it from the transport.
struct NfcMailboxTiming {
    /// How long to wait for the lock to read a message we wrote.
    let consumeTimeout: TimeInterval
    /// How long to wait for the lock's response.
    let responseTimeout: TimeInterval
    let pollInterval: TimeInterval
}

/// Low-level mailbox primitives. Completions are delivered on the NFC session queue.
protocol MailboxTagIO: AnyObject {

    var timing: NfcMailboxTiming { get }

    /// Enables the mailbox before any message exchange.
    func enableMailbox(completion: @escaping (Result<Void, Error>) -> Void)

    /// Writes one message into the mailbox.
    func putMessage(_ data: Data, completion: @escaping (Result<Void, Error>) -> Void)

    /// Polls until the lock has consumed our last message, so the next one can be written.
    func waitUntilConsumed(timeout: TimeInterval, completion: @escaping (Result<Void, Error>) -> Void)

    /// Polls until the lock has written a response, then reads and returns it.
    func waitForMessage(timeout: TimeInterval, completion: @escaping (Result<Data, Error>) -> Void)
}
