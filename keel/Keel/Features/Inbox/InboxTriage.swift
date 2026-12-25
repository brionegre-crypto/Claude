import SwiftUI
import SwiftData

// MARK: - "Get through it" cards (Inbox, under Needs you)

/// The inbox tools that used to hide behind the ••• menu, as four cards plus "Clear my inbox".
struct InboxToolCards: View {
    let newSenders: Int
    let quickWins: Int
    let unread: Int
    let onClear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onClear) {
                HStack(spacing: 12) {
                    Image(systemName: "rectangle.stack.fill")
                        .font(.title3).foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(DS.Palette.calm.gradient, in: RoundedRectangle(cornerRadius: 11))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Clear my inbox").font(DS.Font.headline).foregroundStyle(DS.Palette.ink)
                        Text(unread == 0 ? "One email at a time, with big buttons" : "\(unread) unread · one at a time, with big buttons")
                            .font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.inkSoft)
                }
                .padding(12)
                .background(DS.Palette.elevated, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens your inbox as cards you clear one by one")

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                tool("Catch me up", "A short summary of what's new", "text.alignleft", DS.Palette.accent) { CatchUpView() }
                tool("\(quickWins > 0 ? "\(min(quickWins, 5)) " : "")quick replies", quickWins > 0 ? "About 2 minutes each" : "Nothing quick right now", "bolt.horizontal.circle", DS.Palette.warmth) { QuickRepliesView() }
                tool("Waiting on reply", "Mail you sent with no answer", "arrowshape.turn.up.left", DS.Palette.meeting) { FollowUpsView() }
                tool(newSenders > 0 ? "Screen \(newSenders) sender\(newSenders == 1 ? "" : "s")" : "Screen senders", newSenders > 0 ? "New to you" : "Nobody new waiting", "person.crop.circle.badge.questionmark", DS.Palette.calm) { ScreenerView() }
            }
        }
    }

    private func tool<D: View>(_ title: String, _ detail: String, _ icon: String, _ tint: Color, @ViewBuilder _ dest: @escaping () -> D) -> some View {
        NavigationLink { LazyView(dest()) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Image(systemName: icon).font(.body.weight(.semibold)).foregroundStyle(tint)
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.ink).lineLimit(1)
                Text(detail).font(.caption2).foregroundStyle(DS.Palette.inkSoft).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(DS.Palette.elevated, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Clear my inbox: one email at a time

/// A focus mode for clearing the inbox. One email as a big card, four big buttons, swipe it away and the next appears.
/// People who need you come first, then everything else; newsletters and offers wait until you ask for them.
struct InboxTriageView: View {
    /// Inbox mail when the mode opened (not archived). The queue is a snapshot, so cards don't jump around as mail syncs.
    let source: [EmailMessage]
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var accounts: [MailAccount]
    @Query private var senderScores: [SenderScore]
    @AppStorage(MailSwipe.threadsKey) private var threaded = true

    @State private var queue: [EmailMessage] = []
    @State private var later: [EmailMessage] = []          // newsletters and offers, held back
    @State private var index = 0
    @State private var total = 0
    @State private var cleared = 0
    @State private var drag: CGSize = .zero
    @State private var snoozing = false
    @State private var reply: ComposeDraft?
    @State private var opened: EmailMessage?
    @State private var summary: [String: String] = [:]
    @State private var started = false

    private var current: EmailMessage? { index < queue.count ? queue[index] : nil }
    private var myAddresses: Set<String> { Set(accounts.map { $0.address.lowercased() }) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                if let e = current {
                    card(e)
                        .id(e.id)
                        .transition(.asymmetric(insertion: .scale(scale: 0.96).combined(with: .opacity), removal: .opacity))
                        .padding(.horizontal, DS.Space.m).padding(.top, DS.Space.m)
                    buttons(e)
                } else if started {
                    finished
                }
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DS.Palette.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $opened) { e in EmailDetailView(email: e) }
        }
        // The app's Undo toast lives under this full-screen cover, so it's shown here too, just above the buttons.
        .overlay(alignment: .bottom) { UndoToast().offset(y: -40) }
        .sheet(item: $reply) { ComposeView(draft: $0) }
        .onChange(of: snoozing) { _, on in if !on { withAnimation(DS.spring) { drag = .zero } } }
        // Archived or deleted from the full email: that card is finished, move on.
        .onChange(of: opened) { _, now in
            if now == nil, let e = current, e.isArchived { cleared += 1; next() }
        }
        .confirmationDialog("Bring it back…", isPresented: $snoozing, titleVisibility: .visible) {
            ForEach(InboxView.snoozeOptions(), id: \.0) { option in
                Button("\(option.0) · \(option.1.formatted(date: .abbreviated, time: .shortened))") {
                    if let e = current { snooze(e, until: option.1) }
                }
            }
            Button("Cancel", role: .cancel) { withAnimation(DS.spring) { drag = .zero } }
        }
        .onAppear(perform: build)
        .task(id: current?.id) { await summarize() }
        .background {
            // Keyboard, for iPad and Mac: E done, L later, T task, R reply, → skip, Esc close.
            Group {
                Button("") { if let e = current { done(e) } }.keyboardShortcut("e", modifiers: [])
                Button("") { if current != nil { snoozing = true } }.keyboardShortcut("l", modifiers: [])
                Button("") { if let e = current { task(e) } }.keyboardShortcut("t", modifiers: [])
                Button("") { if let e = current { startReply(e) } }.keyboardShortcut("r", modifiers: [])
                Button("") { skip() }.keyboardShortcut(.rightArrow, modifiers: [])
            }
            .disabled(reply != nil || opened != nil || snoozing)
            .hidden()
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 10) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.body.weight(.semibold))
                        .frame(width: 36, height: 36).background(DS.Palette.elevated, in: Circle())
                }
                .accessibilityLabel("Close")
                .keyboardShortcut(.cancelAction)
                Spacer()
                Text(progressText)
                    .font(DS.Font.mono).tracking(1).foregroundStyle(DS.Palette.inkSoft)
                    .contentTransition(.numericText())
                Spacer()
                Button { skip() } label: {
                    Text("Skip").font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).frame(height: 36).background(DS.Palette.elevated, in: Capsule())
                }
                .disabled(current == nil)
                .accessibilityHint("Leaves this email in your inbox and shows the next one")
            }
            .buttonStyle(.plain)
            .foregroundStyle(DS.Palette.ink)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.Palette.ink.opacity(0.1))
                    Capsule().fill(DS.Palette.calm.gradient)
                        .frame(width: g.size.width * (total == 0 ? 1 : CGFloat(min(index, total)) / CGFloat(total)))
                }
            }
            .frame(height: 4)
            .animation(DS.spring, value: index)
        }
        .padding(.horizontal, DS.Space.m).padding(.top, DS.Space.s)
    }

    private var progressText: String {
        guard current != nil else { return "ALL CLEAR" }
        let left = queue[index...].reduce(0.0) { $0 + minutes($1) }
        let m = max(1, Int(left.rounded(.up)))
        return "\(index + 1) OF \(queue.count) · ABOUT \(m) MIN LEFT"
    }

    private func minutes(_ e: EmailMessage) -> Double {
        needsYou(e) ? Double(InboxBrain.replyMinutes(e)) : 0.3
    }

    // MARK: The card

    private func card(_ e: EmailMessage) -> some View {
        let tilt = Double(drag.width / 22)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SenderAvatar(name: e.fromName, email: e.from, size: 42)
                VStack(alignment: .leading, spacing: 1) {
                    Text(e.fromName.isEmpty ? e.from : e.fromName).font(DS.Font.headline).foregroundStyle(DS.Palette.ink).lineLimit(1)
                    Text(e.receivedAt.formatted(.relative(presentation: .named))).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                Spacer()
                if needsYou(e) {
                    Text("NEEDS YOU").font(DS.Font.mono).tracking(0.8).foregroundStyle(DS.Palette.accent)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(DS.Palette.accent.opacity(0.4)))
                }
            }
            Text(e.subject.isEmpty ? "(No subject)" : e.subject)
                .font(DS.Font.title).foregroundStyle(DS.Palette.ink).lineLimit(3)
            if let s = summary[e.id] ?? e.aiSummary, !s.isEmpty {
                (Text(Image(systemName: "text.alignleft")) + Text(" In short: ").bold() + Text(s))
                    .font(.callout).foregroundStyle(DS.Palette.ink)
                    .lineLimit(3)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.Palette.warmth.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
            }
            Text(preview(e)).font(.callout).foregroundStyle(DS.Palette.ink.opacity(0.85))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                .contentShape(Rectangle())
                .onTapGesture { opened = e }
            HStack {
                if e.hasAttachments {
                    Label("Attachments", systemImage: "paperclip").font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                }
                Spacer()
                Button { opened = e } label: { Label("Open", systemImage: "arrow.up.left.and.arrow.down.right") }
                    .font(DS.Font.caption.weight(.semibold)).buttonStyle(.bordered).buttonBorderShape(.capsule)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(DS.Palette.elevated, in: RoundedRectangle(cornerRadius: 22))
        .overlay(alignment: .center) { dragHint }
        .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
        .offset(drag)
        .rotationEffect(.degrees(tilt))
        .gesture(
            DragGesture(minimumDistance: 14)
                .onChanged { drag = $0.translation }
                .onEnded { v in
                    let w = v.translation.width, h = v.translation.height
                    if w > 120 { done(e) }
                    else if w < -120 { snoozing = true }
                    else if h < -140 && abs(w) < 100 { task(e) }
                    else { withAnimation(DS.spring) { drag = .zero } }
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Done") { done(e) }
        .accessibilityAction(named: "Later") { snoozing = true }
        .accessibilityAction(named: "Make a task") { task(e) }
        .accessibilityAction(named: "Reply") { startReply(e) }
    }

    /// What a swipe will do, shown as the card moves.
    @ViewBuilder private var dragHint: some View {
        let w = drag.width, h = drag.height
        if w > 40 { hint("Done", "checkmark", DS.Palette.calm, Double(min(1, (w - 40) / 80))) }
        else if w < -40 { hint("Later", "clock", DS.Palette.meeting, Double(min(1, (-w - 40) / 80))) }
        else if h < -50 { hint("Task", "checklist", DS.Palette.warmth, Double(min(1, (-h - 50) / 90))) }
    }

    private func hint(_ text: String, _ icon: String, _ color: Color, _ amount: Double) -> some View {
        Label(text, systemImage: icon)
            .font(.title2.weight(.bold)).foregroundStyle(.white)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(color, in: Capsule())
            .opacity(amount)
    }

    private func preview(_ e: EmailMessage) -> String {
        let body = e.bodyPlain.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = body.isEmpty ? e.snippet : body
        return String(text.prefix(1500))
    }

    // MARK: Buttons

    private func buttons(_ e: EmailMessage) -> some View {
        VStack(spacing: 8) {
            HStack {
                big("Later", "clock", DS.Palette.meeting) { snoozing = true }
                big("Task", "checklist", DS.Palette.warmth) { task(e) }
                big("Reply", "arrowshape.turn.up.left.fill", DS.Palette.ink) { startReply(e) }
                big("Done", "checkmark", DS.Palette.calm) { done(e) }
            }
            Text("Swipe right for Done · left for Later · up for Task")
                .font(.caption2).foregroundStyle(DS.Palette.inkSoft)
        }
        .padding(.horizontal, DS.Space.l).padding(.vertical, DS.Space.m)
    }

    private func big(_ title: String, _ icon: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.title2.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 58, height: 58).background(color.gradient, in: Circle())
                Text(title).font(DS.Font.caption).foregroundStyle(DS.Palette.ink)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: Finished

    private var finished: some View {
        VStack(spacing: DS.Space.m) {
            Spacer()
            Image(systemName: "sailboat.fill").font(.system(size: 64)).foregroundStyle(DS.Palette.calm.gradient)
                .symbolEffect(.bounce, value: started)
            Text(cleared > 0 ? "Clear water" : "Nothing to clear").font(DS.Font.hero).foregroundStyle(DS.Palette.ink)
            Text(cleared > 0 ? "You cleared \(cleared) email\(cleared == 1 ? "" : "s")." : "Your inbox has nothing waiting.")
                .font(.body).foregroundStyle(DS.Palette.inkSoft)
            if !later.isEmpty {
                Button {
                    withAnimation(DS.spring) {
                        queue += later
                        total = queue.count
                        later = []
                    }
                } label: {
                    Label("Keep going: \(later.count) newsletter\(later.count == 1 ? "" : "s") and offers", systemImage: "newspaper")
                        .frame(maxWidth: 320)
                }
                .buttonStyle(.bordered).controlSize(.large)
            }
            Button("Done") { dismiss() }.buttonStyle(.borderedProminent).controlSize(.large)
            Spacer()
        }
        .padding()
        .onAppear {
            guard cleared > 0 else { return }
            Haptics.milestone()
            let open = FetchDescriptor<EmailMessage>(predicate: #Predicate { !$0.isArchived })
            if (try? ctx.fetchCount(open)) == 0 { Momentum.recordInboxZero() }
        }
    }

    // MARK: Building the queue

    /// Matches the inbox's Needs you list (unread, from a real person, not you, not a machine), plus the stricter
    /// "waiting on your reply" check, so the cards agree with what you just saw in the list.
    private func needsYou(_ e: EmailMessage) -> Bool {
        guard !myAddresses.contains(e.from.lowercased()) else { return false }
        if MailNoise.needsYou(e, myAddresses: myAddresses) { return true }
        return !e.isRead && !MailNoise.isMachineSender(e) && AutoDrafts.isRealPerson(e)
            && e.receivedAt > Date().addingTimeInterval(-72 * 3600)
    }

    private func build() {
        guard !started else { return }
        let scores = Dictionary(senderScores.map { ($0.sender, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        let live = source.filter { !$0.isArchived }
            .sorted { $0.receivedAt > $1.receivedAt }
            .filter { !threaded || seen.insert($0.threadId.isEmpty ? $0.id : $0.threadId).inserted }
        var people: [EmailMessage] = [], rest: [EmailMessage] = [], reading: [EmailMessage] = []
        for e in live {
            let tab = InboxBrain.tab(e, score: scores[e.from.lowercased()])
            if e.isPinned || needsYou(e) || scores[e.from.lowercased()]?.isVIP == true { people.append(e) }
            else if tab == .newsletters || tab == .promos { reading.append(e) }
            else { rest.append(e) }
        }
        // Unread first within each group: what you haven't seen matters more than what you have.
        func unreadFirst(_ l: [EmailMessage]) -> [EmailMessage] { l.filter { !$0.isRead } + l.filter(\.isRead) }
        queue = unreadFirst(people) + unreadFirst(rest)
        later = reading
        total = queue.count
        started = true
    }

    private func summarize() async {
        guard let e = current, e.aiSummary == nil, summary[e.id] == nil, needsYou(e) else { return }
        let text = preview(e)
        guard text.count > 280 else { return }       // short mail: the body is the summary
        if let s = await AIRouter.shared.summarize("Summarize this email in one short sentence saying what the sender wants:\n\n" + text) {
            let line = s.split(separator: "\n").first.map(String.init) ?? s
            summary[e.id] = line.trimmingCharacters(in: .whitespaces)
        }
    }

    // MARK: Actions

    private func provider(for e: EmailMessage) -> MailProvider? {
        accounts.first { $0.id == e.accountId }.map(MailProviderFactory.make)
    }

    private func conversation(_ e: EmailMessage) -> [EmailMessage] {
        guard threaded, !e.threadId.isEmpty else { return [e] }
        let tid = e.threadId, acc = e.accountId
        let d = FetchDescriptor<EmailMessage>(predicate: #Predicate { $0.threadId == tid && $0.accountId == acc && !$0.isArchived })
        let group = (try? ctx.fetch(d)) ?? []
        return group.isEmpty ? [e] : group
    }

    private func next() {
        withAnimation(DS.spring) {
            drag = .zero
            index += 1
        }
    }

    /// Undo: show that card again.
    private func back(to e: EmailMessage) {
        guard let i = queue.firstIndex(where: { $0.id == e.id }), i < index else { return }
        withAnimation(DS.spring) {
            cleared = max(0, cleared - 1)
            index = i
            drag = .zero
        }
    }

    private func skip() {
        guard current != nil else { return }
        Haptics.tap()
        next()
    }

    private func done(_ e: EmailMessage, message: String? = nil) {
        if !e.isRead { InboxBrain.record(.ignored, sender: e.from, name: e.fromName, ctx: ctx) }
        let group = conversation(e)
        for m in group { m.isArchived = true; m.isRead = true; m.snoozedUntil = nil }
        cleared += 1
        Haptics.success()
        let p = provider(for: e)
        let ids = group.map(\.providerMessageId)
        UndoCenter.shared.offer(message ?? (group.count > 1 ? "Archived conversation" : "Archived"),
                                undo: { withAnimation { for m in group { m.isArchived = false } }; back(to: e) },
                                commit: { Task { for id in ids { try? await p?.archive(id) } } })
        next()
    }

    private func snooze(_ e: EmailMessage, until date: Date) {
        e.snoozedUntil = date
        e.isArchived = true
        cleared += 1
        Haptics.tap()
        UndoCenter.shared.offer("Back \(date.formatted(.relative(presentation: .named)))",
                                undo: { e.snoozedUntil = nil; e.isArchived = false; back(to: e) })
        next()
    }

    /// Makes a task from it (linked back to the email) and clears it from the inbox; the task keeps it.
    private func task(_ e: EmailMessage) {
        let t = TaskItem(title: e.extractedTaskTitle ?? "Reply: \(e.subject)", dueDate: e.extractedDueDate, priority: .medium)
        t.sourceEmailId = e.id
        ctx.insert(t)
        try? CalendarService.shared.push(t)
        e.isRead = true
        done(e, message: "Task made · email archived")
    }

    private func startReply(_ e: EmailMessage) {
        if !e.isRead {
            e.isRead = true
            Task { try? await provider(for: e)?.markRead(e.providerMessageId, read: true) }
        }
        reply = .reply(to: e, all: false, accounts: accounts)
    }
}
