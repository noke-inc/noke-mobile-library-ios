//
//  NfcLog.swift
//  NokeMobileLibrary
//

import Foundation

enum NfcLog {
    static func log(_ message: String, cat: String) {
        print("[Nfc/\(cat)] \(message)")
    }
}
