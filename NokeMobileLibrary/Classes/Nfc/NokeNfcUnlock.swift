//
//  NokeNfcUnlock.swift
//  NokeMobileLibrary
//
//  Public entry point for Infinite (3A) NFC unlock. The app owns the NFCTagReaderSession
//  and passes the connected ISO15693 tag; the library does the rest using the ACL it already holds.
//

import Foundation

public enum NokeNfcError: Error, CustomStringConvertible {
    case unsupportedTag
    case invalidMac(String)
    case macNotResolved
    case notLoggedIn
    case aclRefreshFailed(String)
    /// Same error model as BLE unlock; everything with a BLE equivalent arrives here.
    case signing(NokeDeviceSigningError)
    case transport(String)

    public var description: String {
        switch self {
        case .unsupportedTag:             return "The tag is not a supported Infinite lock chip"
        case .invalidMac(let m):          return "Invalid lock MAC: \(m)"
        case .macNotResolved:             return "The lock MAC could not be read from the tag"
        case .notLoggedIn:                return "No user is set on NokeDeviceManager (currentUserId)"
        case .aclRefreshFailed(let m):    return "The ACL could not be refreshed: \(m)"
        case .signing(let e):             return e.description
        case .transport(let m):           return m
        }
    }
}

extension NfcAclResponseCode {
    var signingError: NokeDeviceSigningError {
        switch self {
        case .aclParseError, .macMismatch: return .aclRejected
        case .aclSignatureParseError, .aclRejected: return .invalidAclSignature
        case .scheduleTimeInvalid: return .aclTimeInvalid
        case .noKey: return .lockIsLocked
        case .success, .unknown: return .unknown
        }
    }
}

extension NfcCommandResponseCode {
    var signingError: NokeDeviceSigningError {
        switch self {
        case .jammed: return .lockJammed
        case .permissionDenied: return .unlockDenied
        case .overlocked: return .overlock
        case .timeInvalid: return .timeOffsetError
        case .scheduleBlocked: return .outOfSchedule
        case .aclExpired: return .aclRejected
        case .cmdSignatureParseError, .cmdRejected: return .commandSignatureFailed
        case .invalidCommand, .cmdParseError, .cmdIdMismatch: return .invalidCommandId
        case .unlockedSuccessfully, .alreadyUnlocked, .unknown: return .unknown
        }
    }
}

#if canImport(CoreNFC)
import CoreNFC
import PhoneKeyCore

/// Serves the ACL the manager stores. A forced refresh (the lock rejected or expired the ACL) re-fetches
/// the user's ACLs through `PhoneKeyAccessService`, which also stores them back in the manager.
@available(iOS 13.0, *)
struct ManagerAclProvider: NfcAclProvider {
    let manager: NokeDeviceManager

    func signedAcl(forMac mac: String?, forceRefresh: Bool,
                   completion: @escaping (Result<NfcSignedAcl, Error>) -> Void) {
        guard let mac = mac else { return completion(.failure(NokeNfcError.invalidMac(""))) }
        guard forceRefresh else { return completion(storedAcl(forMac: mac)) }

        #if compiler(>=5.5) && canImport(_Concurrency)
        guard let userId = manager.currentUserId, let deviceId = manager.deviceID else {
            return completion(.failure(NokeNfcError.notLoggedIn))
        }
        Task {
            do {
                try await PhoneKeyAccessService.shared.refreshAclsAsync(userId: userId, deviceId: deviceId)
                completion(storedAcl(forMac: mac))
            } catch {
                completion(.failure(NokeNfcError.aclRefreshFailed("\(error)")))
            }
        }
        #else
        completion(storedAcl(forMac: mac))
        #endif
    }

    private func storedAcl(forMac mac: String) -> Result<NfcSignedAcl, Error> {
        guard let bulk = manager.getAcl(forMac: mac) else {
            return .failure(NokeNfcError.signing(.missingAcl))
        }
        guard let acl = Data(base64Encoded: bulk.aclBinary), !acl.isEmpty,
              let der = Data(base64Encoded: bulk.aclSignature),
              let signature = try? NfcSignatureFormat.raw64(from: der) else {
            return .failure(NokeNfcError.signing(.invalidAclSignature))
        }
        return .success(NfcSignedAcl(acl: acl, signature: signature))
    }
}

extension NokeDeviceManager {

    /// Unlocks an Infinite lock over NFC.
    ///
    /// - Parameters:
    ///   - tag: The ISO15693 tag from the app's active `NFCTagReaderSession`.
    ///   - mac: The lock MAC (any common format). When nil, it is read from the tag's NDEF data.
    ///     The lock must have an ACL stored via `addAclForNoke`.
    ///   - transport: Chip selection; `.auto` uses the tag's manufacturer code.
    ///   - completion: Called on the main queue.
    @available(iOS 13.0, *)
    public func unlockNfc(tag: NFCISO15693Tag,
                          mac: String? = nil,
                          transport: NokeNfcTransport = .auto,
                          completion: @escaping (Result<Void, NokeNfcError>) -> Void) {
        if let mac = mac {
            performNfcUnlock(tag: tag, mac: mac, transport: transport, completion: completion)
            return
        }
        tag.readNDEF { message, _ in
            let records = (message?.records ?? []).map {
                NfcNdefRecord(typeNameFormat: $0.typeNameFormat.rawValue, type: $0.type, payload: $0.payload)
            }
            guard let resolved = NokeNfcTagParser.mac(from: records) else {
                DispatchQueue.main.async { completion(.failure(.macNotResolved)) }
                return
            }
            self.performNfcUnlock(tag: tag, mac: resolved, transport: transport, completion: completion)
        }
    }

    @available(iOS 13.0, *)
    private func performNfcUnlock(tag: NFCISO15693Tag,
                                  mac: String,
                                  transport: NokeNfcTransport,
                                  completion: @escaping (Result<Void, NokeNfcError>) -> Void) {
        let finish: (Result<Void, NokeNfcError>) -> Void = { result in
            DispatchQueue.main.async { completion(result) }
        }
        guard let normalizedMac = NokeNfcMac.normalize(mac) else { return finish(.failure(.invalidMac(mac))) }
        guard let userId = currentUserId, !userId.isEmpty else { return finish(.failure(.notLoggedIn)) }
        guard let bulk = getAcl(forMac: normalizedMac) ?? getAcl(forMac: mac) else {
            return finish(.failure(.signing(.missingAcl)))
        }
        guard let io = NfcTransportFactory.makeTagIO(for: tag, transport: transport) else {
            return finish(.failure(.unsupportedTag))
        }

        let storedMac = getAcl(forMac: normalizedMac) != nil ? normalizedMac : mac
        let time = AclAnchoredTrustedTime(issuedAtUnix: bulk.issuedAt.timeIntervalSince1970,
                                          storedAtUnix: TimeInterval(bulk.storedAt) / 1000,
                                          storedMonotonic: aclMonotonicAnchor(forMac: storedMac))
        let coordinator = NfcMailboxCoordinator(io: io,
                                                aclProvider: ManagerAclProvider(manager: self),
                                                signer: Ion2CommandSigner(userId: userId, deviceId: deviceID),
                                                time: time,
                                                mac: storedMac)
        coordinator.run { result in
            // The closure also keeps the coordinator alive while the unlock is in flight.
            _ = coordinator
            switch result {
            case .success(let response):
                if response.isSuccess || response.code == .alreadyUnlocked {
                    finish(.success(()))
                } else {
                    finish(.failure(.signing(response.code.signingError)))
                }
            case .failure(let error):
                switch error {
                case NfcCoordinatorError.aclRejected(let code): finish(.failure(.signing(code.signingError)))
                case is NfcTrustedTimeError: finish(.failure(.signing(.timeOffsetError)))
                case let e as NokeNfcError: finish(.failure(e))
                default: finish(.failure(.transport("\(error)")))
                }
            }
        }
    }
}
#endif
