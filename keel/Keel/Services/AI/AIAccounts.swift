import Foundation
import UIKit
import AuthenticationServices
import CryptoKit
import Observation

/// One saved AI account: a key for a provider, with a name you chose ("Work", "Personal").
struct AIAccount: Codable, Identifiable, Hashable {
    var id: String
    var provider: String
    var label: String
    var added: Date

    var aiProvider: AIProvider? { AIProvider(rawValue: provider) }
    var keychainKey: String { "ai.key.\(provider).\(id)" }
}

/// Several AI accounts per provider, one in use at a time.
/// The account list and every key live in iCloud Keychain, so your Mac and iPad see the same accounts.
/// The key in use is also kept in the provider's original slot (`ai.key.<provider>`), so everything
/// that already reads `DirectAI.key(for:)` keeps working without knowing about accounts.
@MainActor @Observable
final class AIAccounts {
    static let shared = AIAccounts()
    private static let listKey = "ai.accounts.v1"

    private(set) var all: [AIAccount] = []

    private init() { load() }

    func accounts(for p: AIProvider) -> [AIAccount] { all.filter { $0.provider == p.rawValue } }

    func activeId(for p: AIProvider) -> String? { UserDefaults.standard.string(forKey: "ai.active.\(p.rawValue)") }

    func active(for p: AIProvider) -> AIAccount? {
        let list = accounts(for: p)
        return list.first { $0.id == activeId(for: p) } ?? list.first
    }

    /// Saves a new account and starts using it.
    @discardableResult
    func add(_ p: AIProvider, label: String, key: String) -> AIAccount {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        // The same key twice just renames the account you already have.
        if var same = accounts(for: p).first(where: { KeychainStore.read($0.keychainKey) == clean }) {
            let name = label.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, let i = all.firstIndex(where: { $0.id == same.id }) { all[i].label = name; same.label = name }
            save()
            use(same)
            return same
        }
        let n = accounts(for: p).count + 1
        let name = label.trimmingCharacters(in: .whitespaces)
        let account = AIAccount(id: UUID().uuidString, provider: p.rawValue,
                                label: name.isEmpty ? "\(p.company) account \(n)" : name, added: .now)
        KeychainStore.save(clean, for: account.keychainKey)
        all.append(account)
        save()
        use(account)
        return account
    }

    /// Switch which account Keel uses for this provider.
    func use(_ a: AIAccount) {
        guard let p = a.aiProvider, let key = KeychainStore.read(a.keychainKey) else { return }
        KeychainStore.save(key, for: p.keychainKey)
        UserDefaults.standard.set(a.id, forKey: "ai.active.\(p.rawValue)")
    }

    func rename(_ a: AIAccount, to label: String) {
        let name = label.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let i = all.firstIndex(where: { $0.id == a.id }) else { return }
        all[i].label = name
        save()
    }

    /// Removes the account. If it was in use, the next one for that provider takes over (or none).
    func remove(_ a: AIAccount) {
        guard let p = a.aiProvider else { return }
        let wasActive = active(for: p)?.id == a.id
        KeychainStore.delete(a.keychainKey)
        all.removeAll { $0.id == a.id }
        save()
        if wasActive {
            if let next = accounts(for: p).first { use(next) } else {
                KeychainStore.delete(p.keychainKey)
                UserDefaults.standard.removeObject(forKey: "ai.active.\(p.rawValue)")
            }
        }
    }

    func key(of a: AIAccount) -> String? { KeychainStore.read(a.keychainKey) }

    /// Reads the list again (another device may have added one) and adopts any key saved the old way
    /// (one key per provider, or set up during onboarding) as an account, so nothing you added is lost.
    func refresh() {
        load()
        var changed = false
        for p in AIProvider.allCases where p != .apple {
            guard let legacy = KeychainStore.read(p.keychainKey), !legacy.isEmpty else { continue }
            let list = accounts(for: p)
            if let match = list.first(where: { KeychainStore.read($0.keychainKey) == legacy }) {
                if activeId(for: p) != match.id { UserDefaults.standard.set(match.id, forKey: "ai.active.\(p.rawValue)") }
                continue
            }
            let account = AIAccount(id: UUID().uuidString, provider: p.rawValue,
                                    label: list.isEmpty ? "My \(p.company) account" : "\(p.company) account \(list.count + 1)", added: .now)
            KeychainStore.save(legacy, for: account.keychainKey)
            all.append(account)
            UserDefaults.standard.set(account.id, forKey: "ai.active.\(p.rawValue)")
            changed = true
        }
        if changed { save() }
    }

    private func load() {
        guard let s = KeychainStore.read(Self.listKey), let d = s.data(using: .utf8),
              let list = try? JSONDecoder().decode([AIAccount].self, from: d) else { all = []; return }
        all = list
    }

    private func save() {
        if let d = try? JSONEncoder().encode(all), let s = String(data: d, encoding: .utf8) { KeychainStore.save(s, for: Self.listKey) }
    }
}

// MARK: - Sign in with OpenRouter

/// OpenRouter's own sign-in (OAuth PKCE). You log in on openrouter.ai, approve Keel, and OpenRouter
/// hands back a key made just for Keel. One OpenRouter account reaches Claude, ChatGPT, Gemini and many more.
@MainActor
final class OpenRouterSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = OpenRouterSignIn()
    private static let callback = "com.keel.app://openrouter"

    enum Failure: LocalizedError {
        case noCode, exchange(String)
        var errorDescription: String? {
            switch self {
            case .noCode: "OpenRouter didn't send a sign-in code back. Try again."
            case .exchange(let why): "OpenRouter sign-in failed: \(why.prefix(160))"
            }
        }
    }

    /// Returns a new API key and the name OpenRouter shows for it.
    func signIn() async throws -> (key: String, label: String?) {
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = Data(bytes).base64URL
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL

        var comps = URLComponents(string: "https://openrouter.ai/auth")!
        comps.queryItems = [
            .init(name: "callback_url", value: Self.callback),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
        ]
        let url: URL = try await withCheckedThrowingContinuation { cont in
            let session = ASWebAuthenticationSession(url: comps.url!, callbackURLScheme: "com.keel.app") { url, err in
                if let url { cont.resume(returning: url) } else { cont.resume(throwing: err ?? URLError(.cancelled)) }
            }
            session.presentationContextProvider = self
            // Shares Safari's sign-in: OpenRouter's login drops you on its dashboard instead of the approve page,
            // so the second try (already logged in) goes straight to "Authorize". To add another account,
            // switch accounts on openrouter.ai first.
            session.prefersEphemeralWebBrowserSession = false
            session.start()
        }
        guard let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "code" })?.value else { throw Failure.noCode }

        var req = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/auth/keys")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "code": code, "code_verifier": verifier, "code_challenge_method": "S256",
        ])
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let key = obj["key"] as? String, !key.isEmpty else {
            throw Failure.exchange("\(status) " + String(decoding: data, as: UTF8.self))
        }
        return (key, await label(for: key))
    }

    /// The key's name on OpenRouter, to tell two accounts apart. Best effort.
    private func label(for key: String) async -> String? {
        var req = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/key")!)
        req.timeoutInterval = 10
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = obj["data"] as? [String: Any], let l = d["label"] as? String, !l.isEmpty, !l.hasPrefix("sk-") else { return nil }
        return l
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }
}
