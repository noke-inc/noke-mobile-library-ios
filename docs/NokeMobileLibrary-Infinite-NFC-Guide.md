# NokeMobileLibrary — Infinite (3A) NFC unlock guide

This guide is for apps adding **NFC unlock for Infinite locks (hardware type `3A`)**. It covers only what is new for NFC. NFC reuses the ION 2 phone key and ACLs described in [the ION 2 upgrade guide](NokeMobileLibrary-ION2-Upgrade-Guide.md); complete sections 2 and 3 of that guide first.

## 1. How NFC differs from BLE
- The lock is unlocked by tapping the phone on it. There is no scanning or BLE connection.
- The **app owns the `NFCTagReaderSession`** (iOS requires it). You detect and connect the ISO15693 tag, then hand it to the library.
- The library does the rest: reads the lock MAC from the tag (if you do not pass it), uses the ACL already stored in `NokeDeviceManager`, signs the command and exchanges the messages with the lock. It retries once and refreshes the ACL when the lock rejects it.
- Errors use the same model as BLE (`NokeDeviceSigningError`), plus a few NFC-only cases.

## 2. Requirements
- iOS 13 or later for NFC (the library itself still supports iOS 12).
- **Near Field Communication Tag Reading** capability on your app target (adds the `TAG` reader session format entitlement).
- `NFCReaderUsageDescription` in `Info.plist`.
- Create the session with `NFCTagReaderSession(pollingOption: .iso15693, delegate: ...)`.

## 3. Prerequisites
Before the user taps a lock, while online:
1. `PhoneKeyAccessService.setSharedClient(...)` is registered, the phone key is provisioned and `NokeDeviceManager.shared().currentUserId` and `.deviceID` are set (they are used to refresh the ACL).
2. The user's ACLs are fetched and stored in the manager under the lock MAC in `AA:BB:CC:DD:EE:FF` format:

```swift
NokeDeviceManager.shared().addAclForNoke(mac: "AA:BB:CC:DD:EE:FF", acl: acl)
```

The library records when each ACL was stored and uses it to derive a trusted time. If an ACL is missing or the lock rejects it, the library tries to refresh it (needs network).

## 4. Unlock
```swift
import CoreNFC

func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
    guard case .iso15693(let tag) = tags.first else { return }
    session.connect(to: tags.first!) { error in
        guard error == nil else { return session.invalidate(errorMessage: "Could not connect") }
        NokeDeviceManager.shared().unlockNfc(tag: tag) { result in   // main queue
            switch result {
            case .success:
                session.alertMessage = "Unlocked"
                session.invalidate()
            case .failure(let error):
                session.invalidate(errorMessage: error.description)
            }
        }
    }
}
```

Optional arguments:
- `mac:` lock MAC in any common format. If omitted, it is read from the tag's NDEF data (`.macNotResolved` if not possible).
- `transport:` `.auto` (default, chosen from the tag's manufacturer code), `.st25dv` or `.ntag5`.

## 5. Handling errors
`unlockNfc` completes with `Result<Void, NokeNfcError>`. An already-unlocked lock is reported as success.

| Error | Meaning | Suggested client action |
|---|---|---|
| `.signing(NokeDeviceSigningError)` | Same errors as BLE (see section 4 of the ION 2 guide) | Same handling as BLE |
| `.unsupportedTag` | Tag is not a supported Infinite chip | Show a message |
| `.invalidMac` / `.macNotResolved` | MAC missing or unreadable | Pass `mac:` explicitly |
| `.notLoggedIn` | `currentUserId` is not set | Set it before unlocking |
| `.aclRefreshFailed` | ACL refresh failed (usually network) | Retry when online |
| `.transport` | Tag lost or NFC communication failed | Ask the user to hold the phone steady and tap again |

Firmware responses with a BLE equivalent map as follows: ACL parse error / MAC mismatch → `aclRejected`; ACL signature parse / verify failed → `invalidAclSignature`; ACL schedule time invalid → `aclTimeInvalid`; no key → `lockIsLocked`; jammed → `lockJammed`; permission denied → `unlockDenied`; overlocked → `overlock`; time invalid → `timeOffsetError`; schedule blocked → `outOfSchedule`; ACL expired → `aclRejected`; command signature errors → `commandSignatureFailed`; invalid command / parse error / id mismatch → `invalidCommandId`. Missing ACL maps to `missingAcl`.

## 6. Checklist
- [ ] ION 2 prerequisites done (phone key provisioned, `setSharedClient`, stable `deviceId`).
- [ ] NFC capability and `NFCReaderUsageDescription` added.
- [ ] `currentUserId` and `deviceID` set on `NokeDeviceManager`.
- [ ] ACLs stored with `addAclForNoke(mac:acl:)` using `AA:BB:CC:DD:EE:FF`.
- [ ] `NFCTagReaderSession` created and connected by the app, tag passed to `unlockNfc`.
- [ ] `NokeNfcError` handled, with `.signing` treated like BLE errors.
