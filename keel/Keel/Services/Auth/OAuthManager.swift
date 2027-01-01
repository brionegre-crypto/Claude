import Foundation
import AuthenticationServices
import CryptoKit
import Security

/// OAuth 2.0 + PKCE for Gmail and Outlook using ASWebAuthenticationSession (no client secret in the app).
@MainActor
final class OAuthManager: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = OAuthManager()

    struct Config {
        let authURL: URL, tokenURL: URL, clientId: String, redirect: String, scopes: [String]
        var extraParams: [String: String] = [:]
    }

    // ⚠️ Fill in client IDs: Google Cloud Console (iOS client) / Azure App Registration (public client).
    static let google = Config(
        authURL: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
        tokenURL: URL(string: "https://oauth2.googleapis.com/token")!,
        clientId: "893825511742-h5bgc5adfd9f9tf1m6g0dhi4m59ude6n.apps.googleusercontent.com",
        redirect: "com.googleusercontent.apps.893825511742-h5bgc5adfd9f9tf1m6g0dhi4m59ude6n:/oauth2redirect",
        // Calendars come through EventKit on the phone, so only Gmail access is requested.
        scopes: ["openid", "email", "https://www.googleapis.com/auth/gmail.modify"],
        extraParams: ["access_type": "offline", "prompt": "consent"])

    static let microsoft = Config(
        authURL: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize")!,
        tokenURL: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/token")!,
        clientId: "YOUR_AZURE_APP_CLIENT_ID",
        redirect: "msauth.com.briangreenejr.keel://auth",
        scopes: ["offline_access", "openid", "email", "Mail.ReadWrite", "Mail.Send", "Calendars.ReadWrite", "Tasks.ReadWrite"])

    struct Tokens: Codable { var access: String; var refresh: String?; var expiresAt: Date }

    func signIn(_ cfg: Config) async throws -> Tokens {
        let verifier = Self.randomURLSafe(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        var comps = URLComponents(url: cfg.authURL, resolvingAgainstBaseURL: false)!
        comps.queryItems = [
            .init(name: "client_id", value: cfg.clientId),
            .init(name: "redirect_uri", value: cfg.redirect),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: cfg.scopes.joined(separator: " ")),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
        ] + cfg.extraParams.map { .init(name: $0.key, value: $0.value) }

        let scheme = String(cfg.redirect.prefix { $0 != ":" })
        let callback: URL = try await withCheckedThrowingContinuation { cont in
            let session = ASWebAuthenticationSession(url: comps.url!, callbackURLScheme: scheme) { url, err in
                if let url { cont.resume(returning: url) } else { cont.resume(throwing: err ?? URLError(.cancelled)) }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            session.start()
        }
        guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "code" })?.value else { throw URLError(.badServerResponse) }

        return try await tokenRequest(cfg, params: [
            "grant_type": "authorization_code", "code": code,
            "redirect_uri": cfg.redirect, "code_verifier": verifier,
        ])
    }

    func refresh(_ cfg: Config, refreshToken: String) async throws -> Tokens {
        var t = try await tokenRequest(cfg, params: ["grant_type": "refresh_token", "refresh_token": refreshToken])
        if t.refresh == nil { t.refresh = refreshToken }
        return t
    }

    private func tokenRequest(_ cfg: Config, params: [String: String]) async throws -> Tokens {
        var req = URLRequest(url: cfg.tokenURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var all = params; all["client_id"] = cfg.clientId
        if cfg.tokenURL.host?.contains("microsoft") == true { all["scope"] = cfg.scopes.joined(separator: " ") }
        req.httpBody = all.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }
            .joined(separator: "&").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let code = (resp as? HTTPURLResponse)?.statusCode, !(200..<300).contains(code) {
            throw MailHTTPError(status: Self.tokenStatus(code, data))
        }
        struct R: Decodable { let access_token: String; let refresh_token: String?; let expires_in: Int }
        let r = try JSONDecoder().decode(R.self, from: data)
        return Tokens(access: r.access_token, refresh: r.refresh_token, expiresAt: Date().addingTimeInterval(TimeInterval(r.expires_in - 60)))
    }

    /// A sign-in that ran out or was taken back is answered with 400 "invalid_grant". To Keel that's signed out (401).
    nonisolated static func tokenStatus(_ code: Int, _ data: Data) -> Int {
        let why = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
        return why == "invalid_grant" || why == "interaction_required" ? 401 : code
    }

    /// Outlook needs Keel's own app id from Microsoft. Until it's filled in, its sign-in page can only show an error.
    static var outlookReady: Bool { !microsoft.clientId.hasPrefix("YOUR_") }

    func handleRedirect(_ url: URL) { /* ASWebAuthenticationSession handles callbacks; kept for deep links */ }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }

    private static func randomURLSafe(_ n: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: n)
        _ = SecRandomCopyBytes(kSecRandomDefault, n, &bytes)
        return Data(bytes).base64URL
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// Tokens and passwords live in the Keychain, never in SwiftData or UserDefaults.
enum KeychainStore {
    // Saved to iCloud Keychain (synchronizable), so AI keys, mail sign-ins and your Keel account are already there
    // on your Mac and iPad. Still end-to-end encrypted by Apple and readable only by Keel.
    private static let any = kSecAttrSynchronizableAny

    static func save(_ value: String, for key: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
                       kSecAttrSynchronizable as String: any] as CFDictionary)
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
                                  kSecValueData as String: Data(value.utf8),
                                  kSecAttrSynchronizable as String: true,
                                  kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]   // allows background sync
        SecItemAdd(add as CFDictionary, nil)
    }

    static func read(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
                                kSecAttrSynchronizable as String: any,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// Removes it here and on your other devices.
    static func delete(_ key: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
                       kSecAttrSynchronizable as String: any] as CFDictionary)
    }

    /// One time: sign-ins saved before (this-device-only) move to iCloud Keychain so your other devices get them.
    static func moveToICloudKeychain() {
        let flag = "keychain.icloud.v1"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrSynchronizable as String: false,
                                kSecReturnAttributes as String: true, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitAll]
        var out: AnyObject?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let items = out as? [[String: Any]] {
            for item in items {
                guard let account = item[kSecAttrAccount as String] as? String, !account.isEmpty,
                      item[kSecAttrService as String] == nil || (item[kSecAttrService as String] as? String ?? "").isEmpty,
                      let data = item[kSecValueData as String] as? Data, let value = String(data: data, encoding: .utf8) else { continue }
                save(value, for: account)
            }
        }
        UserDefaults.standard.set(true, forKey: flag)
    }

    static func saveTokens(_ t: OAuthManager.Tokens, account: String) {
        if let d = try? JSONEncoder().encode(t), let s = String(data: d, encoding: .utf8) { save(s, for: "tokens.\(account)") }
    }

    static func tokens(account: String) -> OAuthManager.Tokens? {
        guard let s = read("tokens.\(account)"), let d = s.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(OAuthManager.Tokens.self, from: d)
    }
}
