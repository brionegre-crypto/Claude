import SwiftUI
import SwiftData

// MARK: - Your teams' work beside your own: Today, Tasks and Calendar

/// Where team work shows. Each can be turned off (Teams → your account button, or Edit Today).
enum TeamsShow {
    static let today = "teams.show.today", tasks = "teams.show.tasks", calendar = "teams.show.calendar"
}

/// Everything, only yours, or one team.
struct TeamChips: View {
    @AppStorage(TeamStore.filterKey) private var filter = "all"
    @State private var store = TeamStore.shared

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Everything", "all")
                chip("Mine", "mine")
                ForEach(store.groups.filter { !$0.waitingToJoin }) { chip($0.name, $0.id) }
            }
        }
    }

    private func chip(_ title: String, _ id: String) -> some View {
        let on = filter == id || (id == "all" && filter != "mine" && store.team(filter) == nil)
        return Button { withAnimation(DS.spring) { filter = id }; Haptics.tap() } label: {
            Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
                .padding(.horizontal, 13).padding(.vertical, 7)
                .foregroundStyle(on ? DS.Palette.canvas : DS.Palette.ink)
                .background(on ? DS.Palette.ink : DS.Palette.elevated, in: Capsule())
                .overlay(Capsule().strokeBorder(DS.Palette.inkSoft.opacity(on ? 0 : 0.25)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Today: team tasks for you, today's team events and what others changed.
struct TeamTodayCard: View {
    @AppStorage(TeamsShow.today) private var on = true
    @AppStorage(TeamStore.filterKey) private var filter = "all"
    @State private var store = TeamStore.shared
    @State private var event: TeamThing?

    private struct Change: Identifiable { var team: Team; var change: TeamChange; var id: String { "\(team.id)\(change.id)" } }

    var body: some View {
        if on && !store.groups.isEmpty { card }
    }

    private var card: some View {
        let known = store.team(filter) != nil || filter == "mine" ? filter : "all"
        let teams = store.shown(known)
        let tasks = store.waiting(known)
        let day = Calendar.current.startOfDay(for: Date())
        let events = store.events(known, from: day, to: day.addingTimeInterval(86_400))
        let since = day.addingTimeInterval(-86_400).timeIntervalSince1970 * 1000
        let changes: [Change] = teams.flatMap { t -> [Change] in
            (t.changes ?? []).filter { $0.at >= since }.map { Change(team: t, change: $0) }
        }.sorted { $0.change.at > $1.change.at }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Teams").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                Spacer()
                if store.badge > 0 { CountBadge(count: store.badge) }
                NavigationLink { LazyView(TeamsHome()) } label: { Text("Open").font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.accent) }
            }
            TeamChips()
            if known == "mine" {
                Label("Only your own things are showing", systemImage: "lock").font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
            } else if tasks.isEmpty && events.isEmpty && changes.isEmpty {
                Text("Nothing new from your teams.").font(.subheadline).foregroundStyle(DS.Palette.inkSoft)
            }
            if !tasks.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    heading("Tasks")
                    ForEach(tasks.prefix(5)) { TeamTodoRow(team: $0.team, task: $0.task) }
                    if tasks.count > 5 { Text("\(tasks.count - 5) more in Tasks").font(.caption).foregroundStyle(DS.Palette.inkSoft) }
                }
            }
            if !events.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    heading("Calendar")
                    ForEach(events) { x in TeamEventRow(team: x.team, event: x.event) { event = x.event } }
                }
            }
            if !changes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    heading("Changed since yesterday")
                    ForEach(changes.prefix(4)) { c in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(c.change.by) \(c.change.what) “\(c.change.title)”").font(.subheadline).foregroundStyle(DS.Palette.ink).lineLimit(2)
                            Spacer(minLength: 0)
                            TeamTag(name: c.team.name)
                        }
                    }
                }
            }
        }
        .bodyCard()
        .sheet(item: $event) { TeamEventSheet(event: $0) }
    }

    private func heading(_ s: String) -> some View { Text(s).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft) }
}

struct TeamEventRow: View {
    let team: Team
    let event: TeamThing
    var tap: () -> Void
    var body: some View {
        Button(action: tap) {
            HStack(spacing: 10) {
                Text(event.data.allDay == true ? "All day" : (event.start ?? Date()).formatted(date: .omitted, time: .shortened))
                    .font(.subheadline.monospacedDigit()).foregroundStyle(DS.Palette.inkSoft)
                Text(event.title).foregroundStyle(DS.Palette.ink).lineLimit(1)
                Spacer(minLength: 0)
                TeamTag(name: team.name)
            }
            .frame(minHeight: 34).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct TeamEventSheet: View {
    let event: TeamThing
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @State private var said: String?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("When", value: TeamCard.detail(TeamItem(kind: "event", title: "", data: TeamData(start: event.data.start, allDay: event.data.allDay))) ?? "")
                    if let p = event.data.place, !p.isEmpty { LabeledContent("Where", value: p) }
                    LabeledContent("From", value: event.by)
                }
                Section {
                    if let said { Text(said).foregroundStyle(DS.Palette.inkSoft) } else {
                        Button("Add to my calendar") {
                            Task { said = await TeamAdopt.add(TeamItem(kind: "event", title: event.title, data: event.data), from: event.by, ctx: ctx); Haptics.success() }
                        }
                    }
                }
            }
            .navigationTitle(event.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Tasks: the chips, and with Everything chosen, the team tasks waiting for you above your own list.
struct TeamTasksStrip: View {
    @AppStorage(TeamsShow.tasks) private var on = true
    @AppStorage(TeamStore.filterKey) private var filter = "all"
    @AppStorage("kitlocal.teams.tasks.open") private var open = false
    @State private var store = TeamStore.shared


    var body: some View {
        if on && !store.groups.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                TeamChips()
                if filter != "mine" && store.team(filter) == nil { waiting }
            }
            .padding(.horizontal, DS.Space.m).padding(.vertical, 4)
        }
    }

    @ViewBuilder private var waiting: some View {
        let tasks = store.waiting("all")
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Button { withAnimation(DS.spring) { open.toggle() } } label: {
                    HStack {
                        Text("From your teams").font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.ink)
                        Text("\(tasks.count)").font(.caption).foregroundStyle(DS.Palette.inkSoft)
                        Spacer()
                        Image(systemName: "chevron.down").font(.caption).rotationEffect(.degrees(open ? 180 : 0)).foregroundStyle(DS.Palette.inkSoft)
                    }
                    .frame(minHeight: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(open ? "Open" : "Closed")
                if open { ForEach(tasks.prefix(12)) { TeamTodoRow(team: $0.team, task: $0.task) } }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(DS.Palette.elevated, in: .rect(cornerRadius: 16))
        }
    }
}

/// Calendar: the teams' events for the days on screen, in one quiet row.
struct TeamCalendarStrip: View {
    let from: Date
    let to: Date
    @AppStorage(TeamsShow.calendar) private var on = true
    @AppStorage(TeamStore.filterKey) private var filter = "all"
    @State private var store = TeamStore.shared
    @State private var event: TeamThing?

    var body: some View {
        if on && !store.groups.isEmpty {
            let known = store.team(filter) != nil || filter == "mine" ? filter : "all"
            let events = store.events(known, from: from, to: to)
            VStack(alignment: .leading, spacing: 6) {
                TeamChips()
                if !events.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { ForEach(events) { x in pill(x.team, x.event) } }
                    }
                }
            }
            .padding(.horizontal).padding(.bottom, 6)
            .sheet(item: $event) { TeamEventSheet(event: $0) }
        }
    }

    private func pill(_ t: Team, _ e: TeamThing) -> some View {
        let c = TeamBadge.color(t.name)
        let start = e.start ?? Date()
        let when = e.data.allDay == true ? start.formatted(.dateTime.weekday(.abbreviated).day()) : start.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        return Button { event = e } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(e.title).font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.ink).lineLimit(1)
                Text("\(when), \(t.name)").font(.caption2).foregroundStyle(c)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(c.opacity(0.13), in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}
