import Foundation
import SwiftData

/// An account whose mail isn't coming in. Keel used to skip it without a word, so an inbox with every account in it
/// quietly became an inbox with only the one that still worked.
struct MailAccountProblem: Identifiable, Equatable {
    enum Kind: Equatable {
        case signedOut          // the sign-in ran out or was turned down
        case notHere            // added on another of your devices, but never signed in on this one
        case failing            // signed in, but nothing has come in for a day
    }
    let id: String              // the account's id
    let provider: MailProviderKind
    let address: String
    let kind: Kind

    var title: String {
        switch kind {
        case .signedOut: "\(provider.displayName) is signed out"
        case .notHere: "\(provider.displayName) isn't signed in on this device"
        case .failing: "\(provider.displayName) isn't updating"
        }
    }
    var detail: String {
        switch kind {
        case .signedOut: "New mail to \(address) isn't coming in. Sign in again to bring it back."
        case .notHere: "You added \(address) on another device. Sign in here to see its mail."
        case .failing: "Keel couldn't get new mail for \(address). If this stays, sign in again."
        }
    }
}

enum MailAccountHealth {
    /// Signing in again is what fixes this (as opposed to no internet, or a server having a bad moment).
    static func isSignedOut(_ error: Error) -> Bool {
        if let e = error as? MailHTTPError { return e.status == 401 }
        if let e = error as? URLError { return e.code == .userAuthenticationRequired }
        if case .auth? = error as? MailNetError { return true }
        return false
    }

    /// What to say about an account after its mail couldn't be fetched; nil when it's likely to pass by itself.
    static func kind(_ error: Error, lastSynced: Date?, now: Date = Date()) -> MailAccountProblem.Kind? {
        if isSignedOut(error) { return .signedOut }
        if let e = error as? URLError, [.notConnectedToInternet, .dataNotAllowed, .cancelled].contains(e.code) { return nil }      // you're offline
        guard let lastSynced else { return .failing }
        return now.timeIntervalSince(lastSynced) > 86_400 ? .failing : nil
    }
}
