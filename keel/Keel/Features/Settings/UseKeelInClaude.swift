import SwiftUI
import AuthenticationServices

/// Settings → Use Keel in Claude: add Keel as a connector in your own Claude app (your own Claude plan, no API key).
/// Claude then sees your day, tasks, notes and promises, and can add tasks; this connects only your own Keel.
struct UseKeelInClaudeView: View {
    @State private var code: String?
    @State private var expires: Date?
    @State private var loading = false
    @State private var error: String?
    @State private var copied = ""
    @State private var account = KeelAccount.shared
    @AppStorage(ClaudeBridge.sentKey) private var sentAt = 0.0
    @State private var sending = false
    @State private var sendFailed = false
    @AppStorage(ClaudeBridge.deleteKey) private var mayDelete = true
    @AppStorage(ClaudeBridge.routineKey) private var mayAddRoutines = true
    @AppStorage(ClaudeBridge.deleteRoutineKey) private var mayDeleteRoutines = true
    @Environment(\.colorScheme) private var scheme

    private var address: String { (KeelServer.baseURL?.appendingPathComponent("mcp").absoluteString) ?? "" }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Use your own Claude plan", systemImage: "calendar.badge.clock").font(DS.Font.headline)
                    Text("Add Keel to the Claude app you already use (Pro, Max, Team or free). Claude can then see your plan, tasks, routines, notes and promises, and add tasks or start a focus session. No API key, and nothing extra to pay.")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                .padding(.vertical, 4)
            }

            if !KeelServer.isConfigured {
                Section {
                    Text("First, sign in. It gives you your own private Keel space for Claude to connect to.").font(DS.Font.caption)
                    SignInWithAppleButton(.signIn) { req in req.requestedScopes = [.fullName, .email] }
                        onCompletion: { result in Task { await account.handle(result) } }
                        .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                        .frame(height: 46)
                    if let m = account.serverMessage { Text(m).font(.caption2).foregroundStyle(DS.Palette.inkSoft) }
                }
            } else {
                Section {
                    step(1, "In Claude (app or claude.ai): Settings → Connectors → Add custom connector.")
                    step(2, "Name it Keel and paste this address:")
                    HStack {
                        Text(address).font(.footnote.monospaced()).lineLimit(2).textSelection(.enabled)
                        Spacer()
                        Button(copied == "address" ? "Copied" : "Copy") { copy(address, "address") }.buttonStyle(.bordered).controlSize(.small)
                    }
                    .accessibilityIdentifier("claudeConnector.address")
                    step(3, "Tap Connect. When Keel's page asks for a connect code, use this one:")
                    if let code, let expires, expires > Date() {
                        HStack {
                            Text(code).font(.title2.monospaced().weight(.semibold)).accessibilityIdentifier("claudeConnector.code")
                            Spacer()
                            Button(copied == "code" ? "Copied" : "Copy") { copy(code, "code") }.buttonStyle(.bordered).controlSize(.small)
                        }
                        Text("Works once, until \(expires.formatted(date: .omitted, time: .shortened)).").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                    }
                    Button { Task { await getCode() } } label: {
                        Label(loading ? "Getting a code…" : (code == nil ? "Get a connect code" : "Get a new code"), systemImage: "key.horizontal.fill")
                    }
                    .disabled(loading)
                    .accessibilityIdentifier("claudeConnector.getCode")
                    if let error { Text(error).font(DS.Font.caption).foregroundStyle(.red) }
                    step(4, "Tap Allow. Done: ask Claude “What's on my plate today in Keel?”")
                } header: { Text("Connect in four steps") } footer: {
                    Text("Changes Claude asks for (like a new task) are made when you open Keel, and every few minutes while it's open. Remove it any time in Claude's Connectors.")
                }
                Section {
                    Button {
                        sending = true
                        Task {
                            sendFailed = !(await ClaudeBridge.uploadSnapshot(ctx: KeelStore.container.mainContext, force: true))
                            sending = false
                            if !sendFailed { Haptics.success() }
                        }
                    } label: {
                        HStack {
                            Label("Send Claude a fresh copy now", systemImage: "arrow.clockwise")
                            Spacer()
                            if sending { ProgressView() }
                        }
                    }
                    .disabled(sending || AIRouter.shared.privateMode)
                    if sentAt > 0 {
                        LabeledContent("Last sent") { Text(Date(timeIntervalSince1970: sentAt), format: .relative(presentation: .named)) }
                    }
                    if sendFailed {
                        Text("Couldn't send it. Check your connection and that you're signed in to Keel.").font(.footnote).foregroundStyle(.red)
                    }
                } header: { Text("What Claude sees") } footer: {
                    Text(AIRouter.shared.privateMode ? "Private mode is on, so nothing is sent." : "Keel sends a fresh copy when you open it, every few minutes while it's open, and when you leave it.")
                }
                Section {
                    Toggle("Delete tasks", isOn: $mayDelete)
                    Toggle("Add routines", isOn: $mayAddRoutines)
                    Toggle("Delete routines", isOn: $mayDeleteRoutines)
                } header: { Text("Claude may") } footer: {
                    Text("Tasks Claude deletes stay in Tasks → ⋯ → Recently deleted for 30 days, and routines in Routines → Recently deleted. Keel tells you when it happens.")
                }
                .onChange(of: mayDelete) { _, _ in share() }
                .onChange(of: mayAddRoutines) { _, _ in share() }
                .onChange(of: mayDeleteRoutines) { _, _ in share() }
            }
        }
        .navigationTitle("Use Keel in Claude")
    }

    /// Claude hears about a changed switch now, not at the next sync.
    private func share() { Task { await ClaudeBridge.uploadSnapshot(ctx: KeelStore.container.mainContext) } }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(n)").font(.caption.weight(.bold)).frame(width: 20, height: 20).background(DS.Palette.accent.opacity(0.15), in: Circle())
            Text(text).font(DS.Font.caption)
        }
    }

    private func copy(_ s: String, _ what: String) {
        UIPasteboard.general.string = s
        copied = what
        Haptics.tap()
    }

    private func getCode() async {
        guard let url = KeelServer.endpoint("connect/code"), let token = KeelServer.accessCode else { return }
        loading = true; defer { loading = false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 15
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if (resp as? HTTPURLResponse)?.statusCode == 200, let c = json?["code"] as? String {
                code = c
                expires = Date().addingTimeInterval(Double(json?["expiresIn"] as? Int ?? 900))
                error = nil
                // Claude needs a fresh copy of your day to show; send one now.
                await ClaudeBridge.uploadSnapshot(ctx: KeelStore.container.mainContext)
                Haptics.success()
            } else {
                error = "Keel's server didn't give a code. Try signing in again in Settings → Account."
            }
        } catch {
            self.error = "Couldn't reach Keel's server. Check your connection and try again."
        }
    }
}
