//
//  PhoneKeyAccessService+Refresh.swift
//  NokeMobileLibrary
//
//  One call that leaves the phone ready to unlock over BLE (ION 2) or NFC.
//

import Foundation
import PhoneKeyCore

#if compiler(>=5.5) && canImport(_Concurrency)
@available(iOS 13.0, watchOS 6.0, *)
extension PhoneKeyAccessService {

    /// Makes sure this phone's key is registered, fetches the user's ACLs and loads them into `NokeDeviceManager`,
    /// so `unlockNfc` and the signing unlock can use them.
    ///
    /// The server keeps one phone key per user. If the ACLs embed a different key (another app registered
    /// its own), this phone's key is registered again and the ACLs are fetched once more.
    ///
    /// Requires `NokeDeviceManager.shared().currentUserId` and `deviceID` to match `userId` and `deviceId`.
    ///
    /// - Returns: The ACLs issued for this phone's key.
    @discardableResult
    public func refreshAclsAsync(userId: String, deviceId: String) async throws -> [BulkPhoneKeyAcl] {
        let facade = PhoneKeyFacade.shared
        var keyId = try await ensureRegisteredKey(userId: userId, deviceId: deviceId, facade: facade)
        var acls = try await generateBulkAclsAsync(PhoneKeyBulkAclRequest(phoneKeyId: keyId)).successfulAcls

        let mismatch = acls.contains {
            facade.isLocalKeyEmbedded(in: $0, userId: userId, deviceId: deviceId) == false
        }
        if mismatch {
            // clearAll also drops the cached ACLs that embed the other key.
            facade.clearAll(userId: userId)
            keyId = try await ensureRegisteredKey(userId: userId, deviceId: deviceId, facade: facade)
            acls = try await generateBulkAclsAsync(PhoneKeyBulkAclRequest(phoneKeyId: keyId)).successfulAcls
        }

        for acl in acls {
            try facade.saveACL(userId: userId, lockMac: acl.lockMac, acl: acl)
            // Registered right away so the NFC time anchor matches the ACL's issue time.
            NokeDeviceManager.shared().addAclForNoke(mac: acl.lockMac, acl: acl)
        }
        return acls
    }

    private func ensureRegisteredKey(userId: String, deviceId: String, facade: PhoneKeyFacade) async throws -> Int {
        let publicKey = try await initializeAsync()
        if let keyId = (try? facade.getPhoneKeyInfo(userId: userId))?.keyId { return keyId }

        let response = try await provisionPhoneKeyAsync(
            PhoneKeyInfoRequest(userId: userId, phoneUdid: deviceId, publicKey: publicKey))
        guard response.isSuccess, let keyId = response.keyId else {
            throw NokeMobileLibraryError.provisioningFailed(reason: response.statusMessage)
        }
        try facade.savePhoneKeyInfo(userId: userId, info: response)
        return keyId
    }
}
#endif
