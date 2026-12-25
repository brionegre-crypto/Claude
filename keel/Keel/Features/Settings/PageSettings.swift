import SwiftUI

// Each main page has its own settings, behind the gear on that page: its layout, its look, the sections it shows
// and every on/off switch that belongs to it. Holding the gear (or "All Keel settings" in the sheet) opens the rest.

enum PageSettingsKind: String, Identifiable {
    case today, inbox, calendar, tasks, notes, body, compass
    var id: String { rawValue }
    var name: String {
        switch self {
        case .today: "Today"
        case .inbox: Custom.name("Correspondence", plain: "Inbox")
        case .calendar: Custom.name("Tide chart", plain: "Calendar")
        case .tasks: Custom.name("Voyage plan", plain: "Tasks")
        case .notes: "Notes"
        case .body: "Body"
        case .compass: "Compass"
        }
    }
}

/// The sheet: the page's own settings, with Done and a way to all of Keel's settings.
struct PageSettingsSheet: View {
    let page: PageSettingsKind
    let openAll: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .cancellationAction) {
                        Button { openAll() } label: { Label("All settings", systemImage: "gearshape") }
                            .labelStyle(.titleAndIcon)
                    }
                }
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .today: TodayCustomizeView()
        case .inbox: InboxDesignSettings(showMailLinks: true)
        case .calendar: CalendarCustomizeView()
        case .tasks: TasksCustomizeView()
        case .notes: NotesCustomizeView()
        case .body: BodyCustomizeView()
        case .compass: CompassCustomizeView()
        }
    }
}

/// The gear for a page. Tap: this page's settings. Hold: this page's settings or all of Keel's.
struct PageSettingsButton: View {
    let page: PageSettingsKind
    @State private var account = KeelAccount.shared
    @State private var open = false
    @State private var openAllAfter = false

    var body: some View {
        Menu {
            Button { open = true } label: { Label("\(page.name) settings", systemImage: "slider.horizontal.3") }
            Button { AppRouter.shared.showSettings = true } label: { Label("All Keel settings", systemImage: "gearshape") }
        } label: {
            Image(systemName: "gearshape")
                .overlay(alignment: .topTrailing) {
                    if !account.isSignedIn { Circle().fill(.red).frame(width: 7, height: 7).offset(x: 3, y: -2) }   // sign-in reminder
                }
        } primaryAction: { open = true }
        .accessibilityLabel("\(page.name) settings")
        .accessibilityHint("Hold for all Keel settings")
        .sheet(isPresented: $open, onDismiss: {
            // "All settings" in the sheet: open them once this sheet has gone, not on top of it.
            if openAllAfter { openAllAfter = false; AppRouter.shared.showSettings = true }
        }) {
            PageSettingsSheet(page: page) { openAllAfter = true; open = false }
        }
    }
}
