//
//  NfcAclProvider.swift
//  NokeMobileLibrary
//
//  Source of the signed ACL the phone sends to the lock.
//

import Foundation

struct NfcSignedAcl {
    /// The ACL bytes the lock verifies and reassembles across chunks.
    let acl: Data
    /// 64-byte raw backend signature over `acl`.
    let signature: Data
}

protocol NfcAclProvider {
    /// - Parameter forceRefresh: when true, bypass the cached ACL and fetch a new one.
    func signedAcl(forMac mac: String?,
                   forceRefresh: Bool,
                   completion: @escaping (Result<NfcSignedAcl, Error>) -> Void)
}
