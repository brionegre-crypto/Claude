import SwiftUI

/// One Compass group on its own page: what's going on right now, things you can do straight away, then every tool.
/// Every part can move or go, and any card can be added (Edit page).
struct CompassGroupPage: View {
    let group: HubGroup
    let stats: [String: String]
    @Namespace private var zoom

    private var key: String { "compass.page." + group.id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                Text(group.subtitle).font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft)
                ArrangePage(key: key, defaults: start, own: own, spacing: 16) { id in part(id) }
                ArrangeButton(key: key).buttonStyle(.bordered).font(DS.Font.caption).tint(group.color).frame(maxWidth: .infinity)
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.bottom, DS.Space.xl)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .background(alignment: .top) { CompassBackdrop(tint: group.color).frame(height: 300).ignoresSafeArea() }
        .navigationTitle(group.title)
    }

    // MARK: What's on it

    private var start: [String] {
        let cards: ([HomeModule]) -> [String] = { list in list.map { PageCard($0).id } }
        switch group.id {
        case "ask": return ["askNow"] + cards([.captainNudge, .captainReplan, .autopilot, .captainWeekly]) + ["tools"]
        case "go": return cards([.nextThing]) + ["timers"] + cards([.forecast, .routine, .planRitual, .todayPlan]) + ["tools"]
        case "calm": return ["breathe", "sounds", "rest"] + cards([.checkIn, .dayCheck]) + ["body:stressNow"] + cards([.avoided, .affirmation]) + ["tools"]
        case "top": return cards([.deliveries, .promises, .followUps, .trips]) + ["tools"]
        case "food": return cards([.meds, .body]) + ["body:drinks", "body:fuel", "body:meals", "tools"]
        case "brain": return cards([.highlight, .favoritePages]) + ["tools"]
        case "back": return cards([.progress, .dayReview, .weeklyReview, .checkIn, .captainWeekly]) + ["tools"]
        case "ahead": return cards([.weekGoals, .intention, .tomorrow, .countdown, .clashes]) + ["tools"]
        case "people": return cards([.keepInTouch, .nextPeople, .followUps, .teams]) + ["tools"]
        default: return ["tools"]
        }
    }

    private var own: [ArrangePiece] {
        var out = [ArrangePiece(id: "tools", title: "Every \(group.title) tool", icon: "square.grid.2x2")]
        switch group.id {
        case "ask": out.append(ArrangePiece(id: "askNow", title: "Ask something", icon: "text.bubble"))
        case "go": out.append(ArrangePiece(id: "timers", title: "Start focus", icon: "timer"))
        case "calm":
            out += [ArrangePiece(id: "breathe", title: "Breathe", icon: "wind"), ArrangePiece(id: "sounds", title: "Calm sounds", icon: "speaker.wave.2"),
                    ArrangePiece(id: "rest", title: "Rest mode", icon: "leaf")]
        default: break
        }
        return out
    }

    @ViewBuilder private func part(_ id: String) -> some View {
        switch id {
        case "askNow": AskNowRow(color: group.color)
        case "timers": StartFocusRow(color: group.color)
        case "breathe": BreatheRow(color: group.color)
        case "sounds": CalmSoundsRow(color: group.color)
        case "rest": RestRow(color: group.color)
        default: tools
        }
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Everything here").font(DS.Font.headline).foregroundStyle(DS.Palette.ink).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10, alignment: .top)], spacing: 10) {
                ForEach(group.tools) { t in
                    NavigationLink { LazyView(t.page().navigationTransition(.zoom(sourceID: "page" + t.id, in: zoom))) } label: { ToolTile(tool: t, stat: stats[t.id], color: group.color) }
                        .buttonStyle(PressStyle()).hoverEffect(.lift)
                        .matchedTransitionSource(id: "page" + t.id, in: zoom)
                        .simultaneousGesture(TapGesture().onEnded { HubRecents.opened(t.id) })
                }
            }
        }
    }
}

/// A titled card for a group page's quick actions.
private struct QuickCard<Content: View>: View {
    let title: String
    let icon: String
    let color: Color
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(DS.Font.headline).foregroundStyle(color)
            content()
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { PremiumSurface() }
    }
}

private struct ChipLabel: View {
    let title: String
    var detail: String? = nil
    var on = false
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(DS.Font.body.weight(.semibold)).foregroundStyle(on ? .white : DS.Palette.ink)
            if let detail { Text(detail).font(.caption).foregroundStyle(on ? .white.opacity(0.85) : DS.Palette.inkSoft).lineLimit(2).multilineTextAlignment(.leading) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity, alignment: .leading)
        .background(on ? AnyShapeStyle(color) : AnyShapeStyle(color.opacity(0.12)), in: .rect(cornerRadius: 14))
        .contentShape(Rectangle())
    }
}

private let chipColumns = [GridItem(.adaptive(minimum: 140), spacing: 8)]

/// Pick a pattern and it opens ready to go.
private struct BreatheRow: View {
    let color: Color
    @AppStorage("breathe.pattern") private var pattern = "box"
    @AppStorage("breathe.minutes") private var minutes = 1
    @State private var open = false
    var body: some View {
        QuickCard(title: "Breathe", icon: "wind", color: color) {
            LazyVGrid(columns: chipColumns, spacing: 8) {
                ForEach(BreathPattern.all) { p in
                    Button { pattern = p.id; open = true; Haptics.tap() } label: { ChipLabel(title: p.title, detail: p.about, color: color) }.buttonStyle(.plain)
                }
            }
            Picker("Length", selection: $minutes) { Text("1 min").tag(1); Text("2 min").tag(2); Text("4 min").tag(4) }
                .pickerStyle(.segmented)
        }
        .navigationDestination(isPresented: $open) { BreatheView() }
    }
}

/// Plays here, and keeps playing while you look around.
private struct CalmSoundsRow: View {
    let color: Color
    @State private var playing = FocusSound.shared.playing
    var body: some View {
        QuickCard(title: "Calm sounds", icon: "speaker.wave.2.fill", color: color) {
            LazyVGrid(columns: chipColumns, spacing: 8) {
                ForEach(FocusSound.Kind.restful) { k in
                    Button { toggle(k) } label: { ChipLabel(title: k.label, detail: playing == k ? "Playing. Tap to stop" : nil, on: playing == k, color: color) }
                        .buttonStyle(.plain).accessibilityAddTraits(playing == k ? .isSelected : [])
                }
            }
            NavigationLink { LazyView(SleepSoundsView()) } label: { Label("Stop by itself after a while", systemImage: "timer").font(DS.Font.caption.weight(.semibold)) }
        }
        .onAppear { playing = FocusSound.shared.playing }
    }
    private func toggle(_ k: FocusSound.Kind) {
        if playing == k { FocusSound.shared.stop() } else { FocusSound.shared.play(k) }
        playing = FocusSound.shared.playing
        Haptics.tap()
    }
}

/// Rest mode in one tap, for today.
private struct RestRow: View {
    let color: Color
    @AppStorage(RestMode.untilKey) private var until = 0.0
    var body: some View {
        let on = until > Date().timeIntervalSince1970
        QuickCard(title: "Rest mode", icon: "leaf.fill", color: color) {
            if on {
                Text(RestMode.bannerText).font(DS.Font.body).foregroundStyle(DS.Palette.ink)
                Button("End rest mode") { RestMode.end() }.buttonStyle(.bordered)
            } else {
                Text("Pauses habits without breaking them and keeps today light.").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                LazyVGrid(columns: chipColumns, spacing: 8) {
                    ForEach(RestMode.Reason.allCases) { r in
                        Button { RestMode.start(days: 1, reason: r) } label: { ChipLabel(title: r.label, color: color) }.buttonStyle(.plain)
                    }
                }
            }
            NavigationLink { LazyView(RestModeView()) } label: { Label("More days and options", systemImage: "calendar").font(DS.Font.caption.weight(.semibold)) }
        }
    }
}

private struct StartFocusRow: View {
    let color: Color
    var body: some View {
        QuickCard(title: "Start now", icon: "timer", color: color) {
            Button { AppRouter.shared.showFocus = true; Haptics.tap() } label: { Label("Start focus", systemImage: "play.fill").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large).tint(color)
            HStack(spacing: 8) {
                NavigationLink { LazyView(QuickWinsView()) } label: { ChipLabel(title: "Quick wins", detail: "5 minutes or less", color: color) }
                NavigationLink { LazyView(VisualTimerView()) } label: { ChipLabel(title: "Visual timer", detail: "See time passing", color: color) }
            }
            .buttonStyle(.plain).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct AskNowRow: View {
    let color: Color
    var body: some View {
        QuickCard(title: "Ask", icon: "text.bubble.fill", color: color) {
            NavigationLink { LazyView(AssistantView()) } label: { ChipLabel(title: "Ask the Captain", detail: "Answers, plans and things done for you", on: true, color: color) }
            LazyVGrid(columns: chipColumns, spacing: 8) {
                NavigationLink { LazyView(AskKeelView(scope: .notes)) } label: { ChipLabel(title: "Your notes", color: color) }
                NavigationLink { LazyView(AskKeelView(scope: .mail)) } label: { ChipLabel(title: "Your inbox", color: color) }
                NavigationLink { LazyView(TalkView()) } label: { ChipLabel(title: "Talk instead", color: color) }
            }
        }
        .buttonStyle(.plain)
    }
}
