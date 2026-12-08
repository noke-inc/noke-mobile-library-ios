//
//  NfcTrustedTime.swift
//  NokeMobileLibrary
//
//  Trusted time for the NFC command timestamp. Firmware requires authentic UNIX time
//  that does not come from the user-changeable phone clock.
//

import Foundation

protocol NfcTrustedTimeSource {
    /// Verified UNIX time in seconds. Throws if no trusted value is available.
    func currentUnixTime() throws -> UInt64
}

enum NfcTrustedTimeError: Error, CustomStringConvertible {
    case unavailable
    case clockMovedBackwards

    var description: String {
        switch self {
        case .unavailable:         return "Trusted time is not available"
        case .clockMovedBackwards: return "Elapsed time since ACL was stored is negative"
        }
    }
}

/// Monotonic clock that keeps counting while the device sleeps; resets on reboot.
enum NfcMonotonicClock {
    static func now() -> TimeInterval {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        let nanos = Double(mach_continuous_time()) * Double(info.numer) / Double(info.denom)
        return nanos / 1_000_000_000
    }
}

/// Server time anchored to the ACL: `issuedAt + time elapsed since the ACL was stored`.
///
/// Elapsed time uses the monotonic clock when the anchor is still valid. After a reboot
/// the monotonic anchor is lost and elapsed falls back to the wall clock.
struct AclAnchoredTrustedTime: NfcTrustedTimeSource {
    let issuedAtUnix: TimeInterval
    let storedAtUnix: TimeInterval
    let storedMonotonic: TimeInterval?
    let monotonicNow: () -> TimeInterval
    let wallNowUnix: () -> TimeInterval

    init(issuedAtUnix: TimeInterval,
         storedAtUnix: TimeInterval,
         storedMonotonic: TimeInterval?,
         monotonicNow: @escaping () -> TimeInterval = NfcMonotonicClock.now,
         wallNowUnix: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }) {
        self.issuedAtUnix = issuedAtUnix
        self.storedAtUnix = storedAtUnix
        self.storedMonotonic = storedMonotonic
        self.monotonicNow = monotonicNow
        self.wallNowUnix = wallNowUnix
    }

    func currentUnixTime() throws -> UInt64 {
        guard issuedAtUnix > 0 else { throw NfcTrustedTimeError.unavailable }

        let elapsed: TimeInterval
        if let stored = storedMonotonic, monotonicNow() >= stored {
            elapsed = monotonicNow() - stored
        } else {
            elapsed = wallNowUnix() - storedAtUnix
        }
        guard elapsed >= 0 else { throw NfcTrustedTimeError.clockMovedBackwards }
        return UInt64((issuedAtUnix + elapsed).rounded(.towardZero))
    }
}
