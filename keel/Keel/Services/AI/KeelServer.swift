import Foundation

/// Where the Keel server lives and how the phone proves it's you.
/// Set in-app (Settings → Claude AI) so no rebuild is needed; Info.plist's KeelAIProxyURL is only a fallback.
enum KeelServer {
    static let addressKey = "keel.server.address"
    static let tokenKey = "keel.session"                 // Keychain item holding the access code

    /// Base URL, e.g. https://keel-backend.yourname.workers.dev
    static var baseURL: URL? {
        if let saved = UserDefaults.standard.string(forKey: addressKey), let url = normalized(saved) { return url }
        guard let plist = Bundle.main.object(forInfoDictionaryKey: "KeelAIProxyURL") as? String,
              !plist.contains("YOUR-BACKEND") else { return nil }
        return normalized(plist)
    }

    static var accessCode: String? { KeychainStore.read(tokenKey) }
    static var isConfigured: Bool { baseURL != nil && !(accessCode ?? "").isEmpty }
    /// Signed in as a tester (not the server's owner): their own space on the server, but Claude only with their own key.
    static let memberKey = "keel.server.member"
    static var isMember: Bool { UserDefaults.standard.bool(forKey: memberKey) }
    /// A tester the owner turned on (Settings → Account → Testing group) may use Claude on the owner's server.
    static let memberAIKey = "keel.server.memberAI"
    static var memberAI: Bool { UserDefaults.standard.bool(forKey: memberAIKey) }
    /// The owner's server runs Claude for the owner and for testers they turned on; everyone else brings their own key.
    static var serverClaude: Bool { isConfigured && (!isMember || memberAI) }

    private static var lastAccessCheck = Date.distantPast
    /// Asks the server whether this device may use Claude there (a tester may have just been turned on or off).
    /// At most every ten minutes; quiet when offline.
    static func refreshAccess(force: Bool = false) async {
        guard isConfigured, force || Date().timeIntervalSince(lastAccessCheck) > 600, let url = endpoint("me") else { return }
        lastAccessCheck = Date()
        var req = URLRequest(url: url)
        req.setValue("Bearer \(accessCode ?? "")", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 15
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        UserDefaults.standard.set(json["member"] as? Bool == true, forKey: memberKey)
        UserDefaults.standard.set(json["ai"] as? Bool == true, forKey: memberAIKey)
    }

    /// One request to the server with this device's key (JSON in and out).
    static func call(_ path: String, method: String = "GET", body: [String: Any]? = nil) async -> [String: Any]? {
        guard let url = endpoint(path), let code = accessCode, !code.isEmpty else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(code)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        req.timeoutInterval = 20
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func save(address: String, accessCode: String) {
        UserDefaults.standard.set(address.trimmingCharacters(in: .whitespacesAndNewlines), forKey: addressKey)
        KeychainStore.save(accessCode.trimmingCharacters(in: .whitespacesAndNewlines), for: tokenKey)
    }

    /// Accepts "keel-backend.x.workers.dev", "https://…", or a pasted ".../v1/messages" URL.
    static func normalized(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.lowercased().hasPrefix("http") { s = "https://" + s }
        for suffix in ["/v1/messages", "/"] where s.hasSuffix(suffix) { s = String(s.dropLast(suffix.count)) }
        return URL(string: s)
    }

    static func endpoint(_ path: String) -> URL? { baseURL?.appendingPathComponent(path) }

    enum CheckResult { case ok, badCode, unreachable(String) }

    /// Calls /health, which checks the access code without spending any AI credits.
    static func check(address: String, accessCode: String) async -> CheckResult {
        guard let url = normalized(address)?.appendingPathComponent("health") else { return .unreachable("That address doesn't look right.") }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(accessCode.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 15
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            switch (resp as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200: return .ok
            case 401: return .badCode
            case let code: return .unreachable("The server answered with error \(code).")
            }
        } catch {
            return .unreachable(error.localizedDescription)
        }
    }
}
