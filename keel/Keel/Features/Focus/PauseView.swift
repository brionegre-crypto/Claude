import SwiftUI
import SwiftData

struct PauseItem: Identifiable { let app: String; var id: String { app } }

/// Keel Pause: a few calm breaths before a distracting app opens (like one sec), then a choice. Counts how often
/// you chose to go back to what mattered.
struct PauseView: View {
    let app: String
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TaskItem> { !$0.isDone }) private var open: [TaskItem]
    @State private var seconds = 6
    @State private var reachedToday = 1
    @Environment(\.openURL) private var openURL
    @State private var breathe = false
    @AppStorage("pause.wentBack") private var wentBack = 0
    @AppStorage("pause.count") private var count = 0

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Circle().fill(DS.Palette.accent.opacity(0.18))
                .frame(width: breathe ? 220 : 120, height: breathe ? 220 : 120)
                .overlay(Image(systemName: "steeringwheel").font(.system(size: 40)).foregroundStyle(DS.Palette.accent))
                .animation(.easeInOut(duration: 3).repeatForever(autoreverses: true), value: breathe)
            Text(seconds > 0 ? "Breathe in… and out." : "What were you about to do?").font(DS.Font.title).multilineTextAlignment(.center)
            if reachedToday > 1 {
                Text("That's \(reachedToday) times you've reached for \(app) today.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            if seconds == 0, let next = ADHDCoach.nextThing(tasks: open, energy: .medium) {
                Text("Your next thing: \(next.title)").font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft).multilineTextAlignment(.center)
            }
            Spacer()
            if seconds == 0 {
                VStack(spacing: 12) {
                    Button { wentBack += 1; PauseLog.decide(app, wentBack: true); dismiss() } label: { Text("Back to what matters").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(DS.Palette.accent).controlSize(.large)
                    Button("Open \(app) anyway") {
                        PauseLog.decide(app, wentBack: false)        // a few minutes' pass, so the pause doesn't loop
                        dismiss()
                        if let u = PauseLog.appURL(app) { openURL(u) }
                    }
                    .buttonStyle(.bordered)
                    if PauseLog.appURL(app) == nil {
                        Text("Switch back to \(app): it'll open without a pause for \(PauseLog.passMinutes) minutes.").font(.caption2).foregroundStyle(DS.Palette.inkSoft)
                    }
                    Text("You chose to go back \(wentBack) of \(count) times.").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                }
            } else {
                Text("\(seconds)").font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit()).foregroundStyle(DS.Palette.inkSoft)
            }
        }
        .padding(28)
        .background(DS.Palette.canvas.ignoresSafeArea())
        .task {
            count += 1
            PauseLog.record(app)
            reachedToday = PauseLog.todayCount(app)
            seconds = PauseLog.seconds(for: app)
            breathe = true
            while seconds > 0 { try? await Task.sleep(for: .seconds(1)); seconds -= 1 }
            Haptics.tap()
        }
    }
}

/// Focus → Keel Pause: how to set it up in Shortcuts.
struct PauseSetupView: View {
    var body: some View {
        List {
            Section {
                Text("Keel Pause shows a few calm breaths before a distracting app opens, then asks what you were about to do. Set it up once per app in the Shortcuts app.")
                    .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
            }
            PauseStatsSection()
            Section("Set it up (2 minutes)") {
                Label("Open Shortcuts → Automation → New Automation", systemImage: "1.circle")
                Label("Choose App → pick the app (Instagram, TikTok…) → Is Opened → Run Immediately", systemImage: "2.circle")
                Label("Next → add the action “Keel Pause” → type the app's name", systemImage: "3.circle")
                Label("Done. Next time you open that app, Keel pauses you first.", systemImage: "4.circle")
                Button("Open Shortcuts", systemImage: "square.2.layers.3d") { if let u = URL(string: "shortcuts://") { UIApplication.shared.open(u) } }
            }
        }
        .navigationTitle("Keel Pause")
    }
}
