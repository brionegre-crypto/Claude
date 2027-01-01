import SwiftUI
import AuthenticationServices
import CloudKit
#if DEBUG
import CoreData
import SwiftData
#endif

/// Your Keel account: Sign in with Apple. The same Apple Account on any iPhone, iPad or Mac is the same Keel:
/// your content syncs through your own iCloud, and your Keel server recognises you, so Claude works everywhere
/// without typing an access code.
@MainActor @Observable
final class KeelAccount {
    static let shared = KeelAccount()

    private static let userKey = "keel.apple.user"
    private(set) var userID: String?
    private(set) var name: String
    private(set) var email: String
    var serverMessage: String?
    var iCloudStatus: String = "Checking…"

    var isSignedIn: Bool { userID != nil }

    /// Set on a device that found your account by itself (local only): it takes your settings from iCloud
    /// instead of overwriting them, and says "Welcome back" while your things arrive.
    static let adoptedKey = "account.adopted"
    static let welcomeKey = "account.welcome"
    /// Signed out on this device only (never synced): your other devices stay signed in.
    static let signedOutKey = "kitlocal.account.signedOut"
    private static var signedOutHere: Bool { UserDefaults.standard.bool(forKey: signedOutKey) }

    /// Automatic sign-in, run once at launch before your data opens. A new iPhone, iPad or Mac on the same
    /// Apple Account finds your Keel account in iCloud Keychain (or your synced settings) and turns iCloud sync
    /// on straight away, so everything loads on the first open: no sign-in, no setup, no restart.
    /// A device that already decided (signed in, signed out, or turned sync off) is left alone.
    static func adoptExistingAccount() {
        let d = UserDefaults.standard
        guard !signedOutHere, d.object(forKey: KeelStore.syncKey) == nil,
              FileManager.default.ubiquityIdentityToken != nil else { return }       // signed in to iCloud here
        let kvs = NSUbiquitousKeyValueStore.default
        kvs.synchronize()
        let remote = { (key: String) in kvs.object(forKey: SettingsSync.prefix + key) }
        let found = KeychainStore.read(userKey) != nil || remote(KeelStore.syncKey) as? Bool == true
        guard found else { return }
        d.set(true, forKey: KeelStore.syncKey)
        d.set(true, forKey: adoptedKey)
        // You've set Keel up before: skip setup, and bring your name and server access along.
        for key in ["onboarding.done", "keel.account.name", "keel.account.email", KeelServer.memberKey, KeelServer.memberAIKey]
        where d.object(forKey: key) == nil {
            if let v = remote(key) { d.set(v, forKey: key) }
        }
        if d.bool(forKey: "onboarding.done") { d.set(true, forKey: welcomeKey) }
    }

    /// Your account was found in iCloud on this device: Keel already has setup done somewhere else.
    var hasExistingSetup: Bool {
        #if DEBUG
        if DemoData.isOn { return false }          // the simulator remembers setups from other runs
        #endif
        return NSUbiquitousKeyValueStore.default.object(forKey: SettingsSync.prefix + "onboarding.done") as? Bool == true
    }

    private init() {
        userID = Self.signedOutHere ? nil : KeychainStore.read(Self.userKey)
        name = UserDefaults.standard.string(forKey: "keel.account.name") ?? ""
        email = UserDefaults.standard.string(forKey: "keel.account.email") ?? ""
    }

    /// Called by the Sign in with Apple button.
    func handle(_ result: Result<ASAuthorization, Error>) async {
        guard case .success(let auth) = result, let cred = auth.credential as? ASAuthorizationAppleIDCredential else {
            if case .failure(let e) = result, (e as? ASAuthorizationError)?.code != .canceled {
                serverMessage = "Sign in didn't finish: \(e.localizedDescription)"
            }
            return
        }
        userID = cred.user
        UserDefaults.standard.removeObject(forKey: Self.signedOutKey)
        KeychainStore.save(cred.user, for: Self.userKey)
        // Apple shares the name and email only the first time; keep them.
        let full = [cred.fullName?.givenName, cred.fullName?.familyName].compactMap { $0 }.joined(separator: " ")
        if !full.isEmpty { name = full; UserDefaults.standard.set(full, forKey: "keel.account.name") }
        if let e = cred.email, !e.isEmpty { email = e; UserDefaults.standard.set(e, forKey: "keel.account.email") }
        if hasExistingSetup { UserDefaults.standard.set(true, forKey: Self.adoptedKey) }     // signing in to an account you already use
        // Turn on iCloud sync; it starts the next time Keel opens.
        UserDefaults.standard.set(true, forKey: KeelStore.syncKey)
        // The switch itself stays on this device; this tells a brand-new device there is an account to find.
        NSUbiquitousKeyValueStore.default.set(true, forKey: SettingsSync.prefix + KeelStore.syncKey)
        Haptics.success()
        if let tokenData = cred.identityToken, let token = String(data: tokenData, encoding: .utf8) {
            await connectServer(identityToken: token)
        }
    }

    enum ServerState { case connected, needsSignIn, unreachable(String) }

    /// Asks the server whether this device's key still works. No AI, no sign-in.
    func serverState() async -> ServerState {
        guard let base = KeelServer.baseURL else { return .unreachable("This device has no server address.") }
        guard let code = KeelServer.accessCode, !code.isEmpty else { return .needsSignIn }
        switch await KeelServer.check(address: base.absoluteString, accessCode: code) {
        case .ok: return .connected
        case .badCode: return .needsSignIn
        case .unreachable(let why): return .unreachable(why)
        }
    }

    /// Apple confirmed it's you: get this device a new key, without signing out first. Returns what to show.
    func reconnect(with cred: ASAuthorizationAppleIDCredential) async -> String {
        guard cred.user == userID else { return "That's a different Apple Account from the one Keel uses here. Sign out first to switch." }
        guard let data = cred.identityToken, let token = String(data: data, encoding: .utf8) else {
            return "Apple didn't send the sign-in proof. Try again."
        }
        serverMessage = nil
        await connectServer(identityToken: token)
        let said = serverMessage ?? "The Keel server didn't answer. Try again in a moment."
        serverMessage = nil                          // shown under the button, not at the top of the page
        return said
    }

    /// Your Keel server checks the Apple sign-in and hands this device its own access key.
    func connectServer(identityToken: String) async {
        guard let url = KeelServer.baseURL?.appendingPathComponent("auth/apple") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["identityToken": identityToken, "device": UIDevice.current.name])
        req.timeoutInterval = 20
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if code == 200, let token = json?["token"] as? String, let base = KeelServer.baseURL {
                KeelServer.save(address: base.absoluteString, accessCode: token)
                let member = json?["member"] as? Bool == true
                UserDefaults.standard.set(member, forKey: KeelServer.memberKey)
                UserDefaults.standard.set(json?["ai"] as? Bool == true, forKey: KeelServer.memberAIKey)
                serverMessage = (json?["claimed"] as? Bool == true)
                    ? "You're the owner of this Keel server. Claude now works on every device you sign in on."
                    : member
                        ? (json?["ai"] as? Bool == true
                            ? "Connected with your own private space. Claude is on for you."
                            : "Connected with your own private space. Claude turns on once you're approved, or add your own key in AI & Privacy.")
                        : "Connected to your Keel server. Claude works on this device."
            } else if code == 403 {
                serverMessage = "Signed in. Claude on this Keel server belongs to its owner; you can add your own AI key in AI & Privacy."
            } else {
                serverMessage = "Signed in. The Keel server didn't answer (\(code)); Claude can be connected later in AI & Privacy."
            }
        } catch {
            serverMessage = "Signed in. Couldn't reach the Keel server right now; try again from Account."
        }
    }

    /// If you stop using Sign in with Apple for Keel (Settings → Apple Account), sign out here too.
    func checkCredential() async {
        // Signed in on another device since Keel opened: pick it up here too (iCloud Keychain brought it over).
        if userID == nil, !Self.signedOutHere, let id = KeychainStore.read(Self.userKey) {
            userID = id
            if UserDefaults.standard.object(forKey: KeelStore.syncKey) == nil {
                UserDefaults.standard.set(true, forKey: KeelStore.syncKey)
                UserDefaults.standard.set(true, forKey: Self.adoptedKey)
            }
        }
        guard let id = userID else { return }
        let state = try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: id)
        // Only when you turned it off. "Not found" also comes back when Apple can't say (offline, a new device).
        if state == .revoked { signOut() }
    }

    func refreshICloudStatus() async {
        guard KeelStore.cloudKitAvailable else { iCloudStatus = "iCloud sync isn't available in this build"; return }   // CloudKit would stop the app
        let s = try? await CKContainer(identifier: KeelStore.cloudID).accountStatus()
        iCloudStatus = switch s {
        case .available: "Signed in to iCloud"
        case .noAccount: "Not signed in to iCloud on this device"
        case .restricted: "iCloud is restricted on this device"
        case .temporarilyUnavailable: "iCloud is temporarily unavailable"
        default: "iCloud status unknown"
        }
    }

    /// Signs this device out of the account; your other devices stay signed in. Your data stays on the device; sync
    /// stops after Keel restarts.
    func signOut() {
        TeamStore.shared.clear()                     // teams belong to the account, not the device
        userID = nil
        UserDefaults.standard.set(true, forKey: Self.signedOutKey)
        UserDefaults.standard.set(false, forKey: KeelStore.syncKey)
        UserDefaults.standard.removeObject(forKey: Self.adoptedKey)
    }

    /// Deletes your Keel account: removes every device key your Keel server issued to your Apple ID,
    /// signs out on this device and forgets your name and email. Notes, tasks and the rest stay yours,
    /// on this device and in your own iCloud (erase them in Settings → Data & Storage if you want them gone).
    func deleteAccount() async {
        await TeamAPI.deleteAccounts()               // team sign-ins, alert addresses and memberships on every board server
        if let code = KeelServer.accessCode, code.hasPrefix("ks_"), let url = KeelServer.endpoint("auth/account") {
            var req = URLRequest(url: url)
            req.httpMethod = "DELETE"
            req.setValue("Bearer \(code)", forHTTPHeaderField: "Authorization")
            req.timeoutInterval = 20
            _ = try? await URLSession.shared.data(for: req)
            if let base = KeelServer.baseURL { KeelServer.save(address: base.absoluteString, accessCode: "") }
        }
        signOut()
        KeychainStore.delete(Self.userKey)           // the account is gone, so every device forgets it
        NSUbiquitousKeyValueStore.default.removeObject(forKey: SettingsSync.prefix + KeelStore.syncKey)
        // The server no longer holds your booking page or push address, so turn those off here too.
        UserDefaults.standard.set(false, forKey: BookingLink.onKey)
        UserDefaults.standard.removeObject(forKey: BookingLink.urlKey)
        UserDefaults.standard.removeObject(forKey: MailPush.tokenKey)
        name = ""; email = ""
        UserDefaults.standard.removeObject(forKey: "keel.account.name")
        UserDefaults.standard.removeObject(forKey: "keel.account.email")
        serverMessage = "Your Keel account is deleted. To also stop Keel using Sign in with Apple, go to iPhone Settings → your name → Sign in with Apple → Keel → Stop Using."
        Haptics.success()
    }

    #if DEBUG
    /// Developer-only: creates the iCloud record types for every synced model in the Development environment,
    /// so they can be deployed to Production in the CloudKit Console (TestFlight and App Store use Production).
    static func initializeCloudSchema() throws {
        let url = URL.temporaryDirectory.appendingPathComponent("keel-schema.store")
        let desc = NSPersistentStoreDescription(url: url)
        desc.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: KeelStore.cloudID)
        desc.shouldAddStoreAsynchronously = false
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: KeelStore.syncedTypes) else { return }
        let c = NSPersistentCloudKitContainer(name: "KeelSchema", managedObjectModel: model)
        c.persistentStoreDescriptions = [desc]
        var loadError: Error?
        c.loadPersistentStores { _, e in loadError = e }
        if let loadError { throw loadError }
        try c.initializeCloudKitSchema()
        if let store = c.persistentStoreCoordinator.persistentStores.first { try c.persistentStoreCoordinator.remove(store) }
    }
    #endif
}

/// Settings → Account.
struct AccountView: View {
    @State private var account = KeelAccount.shared
    @AppStorage(KeelStore.syncKey) private var syncOn = false
    @State private var bridge = RemindersBridge.isThisDevice
    @State private var schemaResult: String?
    @State private var confirmDelete = false
    @State private var reconnecting = false
    @State private var reconnectNote: String?
    @Environment(\.authorizationController) private var authorization
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        List {
            Section {
                if account.isSignedIn {
                    HStack(spacing: 14) {
                        Image(systemName: "person.crop.circle.fill").font(.system(size: 44)).foregroundStyle(DS.Palette.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.name.isEmpty ? "Your Keel account" : account.name).font(DS.Font.headline)
                            Text(account.email.isEmpty ? "Signed in with Apple" : account.email).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                    }
                    .padding(.vertical, 4)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("One Keel on every device").font(DS.Font.title)
                        Text("Sign in with your Apple Account on your iPhone, iPad and Mac. Your tasks, notes, habits and everything you make stay the same everywhere, synced privately through your own iCloud.")
                            .font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft)
                    }
                    .padding(.vertical, 6)
                    AccountButtons()
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
            } footer: {
                if let m = account.serverMessage { Text(m) }
            }

            Section {
                Toggle("iCloud Sync", isOn: $syncOn)
                LabeledContent("This device", value: KeelStore.syncState == "on" ? "Syncing" : KeelStore.syncState == "off" ? "Not syncing" : "Problem")
                LabeledContent("iCloud", value: account.iCloudStatus)
                if KeelStore.syncState != "on" && KeelStore.syncState != "off" {
                    Text(KeelStore.syncState).font(DS.Font.caption).foregroundStyle(.orange)
                }
                if syncOn != (KeelStore.syncState == "on") {
                    Label("Close and reopen Keel to \(syncOn ? "start" : "stop") syncing.", systemImage: "arrow.clockwise")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.accent)
                }
            } header: { Text("Sync") } footer: {
                Text("Syncs tasks, notes, habits, goals, people, medications, food and focus history through your private iCloud. Email isn't copied to iCloud: each device fetches it from your mail accounts. Add your mail accounts on each device in Settings → Mail Accounts.")
            }

            Section {
                Toggle("Link Apple Reminders on this device", isOn: Binding(get: { bridge }, set: { bridge = $0; RemindersBridge.isThisDevice = $0 }))
            } footer: {
                Text("Keep this on for one device only (your iPhone by default). Reminders already syncs through iCloud, so linking it on every device would create copies.")
            }

            if account.isSignedIn && KeelServer.isConfigured && !KeelServer.isMember {
                Section {
                    NavigationLink { TestingGroupView() } label: { Label("Testing group", systemImage: "person.3.fill") }
                } footer: {
                    Text("Choose which testers can use Claude on your key. Everyone else uses their own.")
                }
            }

            if account.isSignedIn {
                Section {
                    Button { Task { await reconnect() } } label: {
                        HStack {
                            Label("Reconnect to Keel server", systemImage: "server.rack")
                            Spacer()
                            if reconnecting { ProgressView() }
                        }
                    }
                    .disabled(reconnecting)
                    if let reconnectNote {
                        Text(reconnectNote).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                    Button("Sign Out on This Device", role: .destructive) { account.signOut() }
                    Button("Delete Account…", systemImage: "person.crop.circle.badge.xmark", role: .destructive) { confirmDelete = true }
                } footer: {
                    Text("Signing out keeps everything on this device and stops syncing after Keel restarts. Your iCloud copy is untouched. Deleting your account also removes it from the Keel server.")
                }
                .confirmationDialog("Delete your Keel account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete Account", role: .destructive) { Task { await account.deleteAccount() } }
                } message: {
                    Text("This removes your account from the Keel server and signs you out on this device. Your notes, tasks and other content stay on your devices and in your iCloud.")
                }
            }

            #if DEBUG
            Section {
                Button("Create iCloud schema (Development)") {
                    do { try KeelAccount.initializeCloudSchema(); schemaResult = "Done. Deploy it to Production in the CloudKit Console." }
                    catch { schemaResult = error.localizedDescription }
                }
                if let schemaResult { Text(schemaResult).font(DS.Font.caption) }
            } header: { Text("Developer") }
            #endif
        }
        .navigationTitle("Account")
        .task {
            await account.refreshICloudStatus()
            await account.checkCredential()
            await KeelServer.refreshAccess(force: true)
        }
    }

    /// Already connected: says so. Otherwise asks Apple to confirm it's you and gets this device a new key.
    private func reconnect() async {
        reconnecting = true
        reconnectNote = nil
        defer { reconnecting = false }
        switch await account.serverState() {
        case .connected:
            reconnectNote = "Connected. This device can reach your Keel server, so there's nothing to fix."
            Haptics.success()
        case .unreachable(let why):
            reconnectNote = "Couldn't reach the Keel server. \(why)"
        case .needsSignIn:
            do {
                let result = try await authorization.performRequest(ASAuthorizationAppleIDProvider().createRequest())
                guard case .appleID(let cred) = result else { reconnectNote = "Apple didn't confirm the sign-in. Try again."; return }
                reconnectNote = await account.reconnect(with: cred)
            } catch {
                let canceled = (error as? ASAuthorizationError)?.code == .canceled
                reconnectNote = canceled ? "Not reconnected: the Apple sign-in was closed." : "Apple couldn't sign you in: \(error.localizedDescription)"
            }
        }
    }
}

/// "Sign up" for someone new, "Sign in" for an account you already have. Both are Sign in with Apple:
/// a new Apple Account makes a new Keel account, a known one opens yours (and its data, through iCloud).
struct AccountButtons: View {
    var onDone: () -> Void = {}
    @State private var account = KeelAccount.shared
    @State private var signingIn = false
    @Environment(\.colorScheme) private var scheme

    init(onDone: @escaping () -> Void = {}) { self.onDone = onDone }

    var body: some View {
        VStack(spacing: 10) {
            if signingIn {
                SignInWithAppleButton(.signIn, onRequest: request, onCompletion: complete)
                    .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                    .frame(height: 48)
                Button("New to Keel? Sign up") { withAnimation(DS.spring) { signingIn = false } }
                    .font(DS.Font.caption)
            } else {
                SignInWithAppleButton(.signUp, onRequest: request, onCompletion: complete)
                    .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                    .frame(height: 48)
                Button("Already have a Keel account? Sign in") { withAnimation(DS.spring) { signingIn = true } }
                    .font(DS.Font.caption)
            }
        }
        .buttonStyle(.borderless)
    }

    private func request(_ req: ASAuthorizationAppleIDRequest) { req.requestedScopes = [.fullName, .email] }
    private func complete(_ result: Result<ASAuthorization, Error>) {
        Task { await account.handle(result); onDone() }
    }
}

/// Over the top of the app: "Welcome back" while a new device fills from iCloud, or (after signing in by hand)
/// a note to reopen Keel, because iCloud sync starts when Keel opens.
struct AccountSyncBanner: View {
    @AppStorage(KeelAccount.welcomeKey) private var welcome = false
    @AppStorage(KeelStore.syncKey) private var syncOn = false
    @State private var hidden = false

    private var needsReopen: Bool { syncOn && KeelStore.cloudKitAvailable && KeelStore.syncState == "off" }

    var body: some View {
        Group {
            if hidden {
                EmptyView()
            } else if needsReopen {
                banner("arrow.clockwise.icloud", "Signed in. Close and reopen Keel to load everything from iCloud.")
            } else if welcome {
                banner("icloud.and.arrow.down", "Welcome back. Your Keel is loading from iCloud.")
                    .task {
                        try? await Task.sleep(for: .seconds(10))
                        withAnimation(DS.spring) { welcome = false }
                    }
            }
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private func banner(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.title3).foregroundStyle(DS.Palette.accent)
            Text(text).font(DS.Font.caption).foregroundStyle(DS.Palette.ink).frame(maxWidth: .infinity, alignment: .leading)
            Button { withAnimation(DS.spring) { hidden = true; welcome = false } } label: {
                Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
            }
            .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal).padding(.top, 4)
    }
}
