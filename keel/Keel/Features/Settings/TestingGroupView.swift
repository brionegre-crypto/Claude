import SwiftUI

/// Settings → Account → Testing group (owner only): everyone who signed in to Keel with their own Apple ID, each
/// in their own private space. Turn Claude on for the testers you choose; it runs on your key with a daily limit
/// for each. Anyone you haven't turned on, including people who install Keel from the App Store later, can't use it.
struct TestingGroupView: View {
    struct Tester: Identifiable {
        let id: String, email: String, device: String, since: Date, used: Int
        var ai: Bool
    }
    @State private var testers: [Tester] = []
    @State private var limit = 40
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        List {
            if loading {
                Section { HStack { ProgressView(); Text("Loading…").foregroundStyle(DS.Palette.inkSoft) } }
            } else if failed {
                Section { Text("Couldn't reach your Keel server. Try again in a moment.").foregroundStyle(DS.Palette.inkSoft) }
            } else if testers.isEmpty {
                Section {
                    Text("No testers yet. When someone in your TestFlight group signs in with Apple, they show up here.")
                        .foregroundStyle(DS.Palette.inkSoft)
                }
            } else {
                Section {
                    Button("Turn on for everyone here", systemImage: "checkmark.circle") { Task { await setAll(true) } }
                        .disabled(testers.allSatisfy(\.ai))
                    Button("Turn off for everyone", systemImage: "xmark.circle", role: .destructive) { Task { await setAll(false) } }
                        .disabled(!testers.contains(where: \.ai))
                } footer: {
                    Text("Up to \(limit) Claude requests a day each, on your key. They never see your data.")
                }
                Section("Testers") {
                    ForEach($testers) { $t in
                        Toggle(isOn: Binding(get: { t.ai }, set: { on in $t.ai.wrappedValue = on; Task { await set(t.id, on) } })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.email.isEmpty ? "Hidden email" : t.email).font(DS.Font.body).lineLimit(1)
                                Text([t.device, "since " + t.since.formatted(date: .abbreviated, time: .omitted), t.used > 0 ? "\(t.used) today" : ""]
                                        .filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                            }
                        }
                        .tint(DS.Palette.accent)
                    }
                }
            }
        }
        .navigationTitle("Testing group")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        guard let json = await KeelServer.call("members") else { failed = true; loading = false; return }
        limit = json["limit"] as? Int ?? limit
        testers = ((json["members"] as? [[String: Any]]) ?? []).compactMap { m in
            guard let id = m["id"] as? String else { return nil }
            let since = (m["since"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
            return Tester(id: id, email: m["email"] as? String ?? "", device: m["device"] as? String ?? "",
                          since: since, used: m["used"] as? Int ?? 0, ai: m["ai"] as? Bool ?? false)
        }
        failed = false
        loading = false
    }

    private func set(_ id: String, _ on: Bool) async {
        if await KeelServer.call("members/ai", method: "POST", body: ["id": id, "on": on]) == nil { await load() }   // didn't save: show the truth
        Haptics.tap()
    }

    private func setAll(_ on: Bool) async {
        _ = await KeelServer.call("members/ai", method: "POST", body: ["all": true, "on": on])
        Haptics.success()
        await load()
    }
}
