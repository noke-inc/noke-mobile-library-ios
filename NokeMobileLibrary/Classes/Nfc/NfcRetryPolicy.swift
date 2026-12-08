//
//  NfcRetryPolicy.swift
//  NokeMobileLibrary
//
//  Maps a lock response code to the next step. Working policy, not confirmed by firmware.
//  ACL/time/schedule rejections refetch the ACL (same as the BLE ION2 flow); mechanical or
//  nonce issues re-run with the same ACL.
//

import Foundation

enum NfcRetryAction: Equatable {
    /// Unlocked (or already unlocked).
    case succeed
    /// Re-run the exchange with the same ACL (gets a fresh nonce).
    case retrySameAcl
    /// Fetch a fresh ACL, then re-run.
    case refetchAcl
    /// Give up and surface the code.
    case terminal
}

enum NfcRetryPolicy {

    static func action(forAcl code: NfcAclResponseCode) -> NfcRetryAction {
        switch code {
        case .success:
            return .succeed
        case .aclRejected,
             .scheduleTimeInvalid:
            return .refetchAcl
        case .aclParseError,
             .aclSignatureParseError,
             .macMismatch,
             .noKey,
             .unknown:
            return .terminal
        }
    }

    static func action(forCommand code: NfcCommandResponseCode) -> NfcRetryAction {
        switch code {
        case .unlockedSuccessfully,
             .alreadyUnlocked:
            return .succeed
        case .aclExpired,
             .timeInvalid,
             .scheduleBlocked:
            return .refetchAcl
        case .jammed,
             .cmdIdMismatch,
             .cmdParseError,
             .cmdSignatureParseError:
            return .retrySameAcl
        case .permissionDenied,
             .overlocked,
             .invalidCommand,
             .cmdRejected,
             .unknown:
            return .terminal
        }
    }
}
