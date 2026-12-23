import SwiftUI

/// Notices when the screen stalls (the main thread busy for more than ~120 ms, a visible stutter) and notes where:
/// which tab was open and whether sync was running. Kept on this device, newest 100, in Settings → Data & Storage
/// → Slow moments, so you can send the list and the exact cause gets fixed. Costs one tiny check every quarter second.
final class LagWatch: @unchecked Sendable {
    static let shared = LagWatch()
    private let queue = DispatchQueue(label: "keel.lagwatch", qos: .utility)
    private var timer: DispatchSourceTimer?
    private static let key = "lag.moments.v1"

    struct Moment: Codable, Identifiable {
        var at: Date
        var ms: Int
        var place: String
        var syncing: Bool
        var step: String? = nil           // which sync job was running
        var id: Date { at }
    }

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 5, repeating: 0.25, leeway: .milliseconds(20))
        t.setEventHandler {
            let sent = Date()
            DispatchQueue.main.async {
                let ms = Int(Date().timeIntervalSince(sent) * 1000)
                guard ms >= 120, UIApplication.shared.applicationState == .active else { return }
                MainActor.assumeIsolated {
                    // One freeze queues several checks; they all report the same freeze (4 s showed as 4, 3, 2, 1 s).
                    // Keep only the first, which measured all of it.
                    guard sent >= LagWatch.lastStallEnd else { return }
                    LagWatch.lastStallEnd = sent.addingTimeInterval(Double(ms) / 1000)
                    LagWatch.record(Moment(at: sent, ms: ms, place: LagWatch.name(AppRouter.shared.tab), syncing: SyncEngine.shared.isSyncing, step: SyncEngine.step.isEmpty ? nil : SyncEngine.step))
                }
            }
        }
        t.resume()
        timer = t
    }

    // How long each opening took, from the first frame until Reminders and mail were all in.
    private static let openKey = "lag.opens.v1"
    static func recordOpening(ms: Int) {
        UserDefaults.standard.set(Array(([ms] + openings).prefix(20)), forKey: openKey)
    }
    static var openings: [Int] { UserDefaults.standard.array(forKey: openKey) as? [Int] ?? [] }
    static func seconds(_ ms: Int) -> String { String(format: "%.1f s", Double(ms) / 1000) }

    @MainActor static var lastStallEnd = Date.distantPast

    @MainActor static func record(_ m: Moment) {
        var all = moments
        all.insert(m, at: 0)
        UserDefaults.standard.set(try? JSONEncoder().encode(Array(all.prefix(100))), forKey: key)
    }

    static var moments: [Moment] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Moment].self, from: $0) } ?? []
    }

    @MainActor static func name(_ t: RootView.Tab) -> String {
        switch t {
        case .tool(let id): return id
        default: return String(describing: t)
        }
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key); UserDefaults.standard.removeObject(forKey: openKey) }

    @MainActor static var report: String {
        let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .medium
        return (["Keel slow moments (\(KeelDiagnostics.version))", "Opening took: " + openings.map { seconds($0) }.joined(separator: ", ")] + moments.map {
            "\(f.string(from: $0.at)) · \($0.ms) ms · \($0.place)\($0.syncing ? " · during sync" + ($0.step.map { " (\($0))" } ?? "") : "")"
        }).joined(separator: "\n")
    }
}

/// Settings → Data & Storage → Slow moments.
struct LagMomentsView: View {
    @State private var moments = LagWatch.moments
    @State private var openings = LagWatch.openings
    var body: some View {
        List {
            if let last = openings.first {
                Section {
                    LabeledContent("Last time", value: LagWatch.seconds(last))
                    LabeledContent("Usually", value: LagWatch.seconds(openings.sorted()[openings.count / 2]))
                } header: { Text("Up to date after opening") } footer: {
                    Text("From Keel appearing until Reminders and all your mail are in.")
                }
            }
            Section {
                if moments.isEmpty {
                    Text("No slow moments recorded. When the screen stalls for more than about a tenth of a second, it shows up here.")
                        .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                ForEach(moments) { m in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(m.ms) ms on \(m.place.capitalized)").font(.subheadline.weight(.semibold))
                            Text(m.at.formatted(date: .abbreviated, time: .standard) + (m.syncing ? " · during sync" + (m.step.map { " (\($0))" } ?? "") : ""))
                                .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                        }
                        Spacer()
                        Circle().fill(m.ms > 1000 ? Color.red : m.ms > 400 ? .orange : .yellow).frame(width: 8, height: 8)
                    }
                }
            } footer: { Text("Kept only on this device. Share the list so the cause can be fixed.") }
            if !moments.isEmpty || !openings.isEmpty {
                Section {
                    ShareLink(item: LagWatch.report) { Label("Share slow moments", systemImage: "square.and.arrow.up") }
                    Button("Clear", role: .destructive) { LagWatch.clear(); moments = []; openings = [] }
                }
            }
        }
        .navigationTitle("Slow moments")
        .premiumBackground(.gray)
    }
}
