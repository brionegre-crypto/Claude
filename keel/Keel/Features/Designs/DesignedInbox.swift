import SwiftUI

/// One pile and what's in it.
struct SortedMail: Identifiable {
    let pile: MailPile
    let mail: [EmailMessage]
    var id: String { pile.rawValue }
}

/// Inbox in Clear day, Time left or Plain words.
struct DesignedInbox: View {
    struct Do {
        let open: (EmailMessage) -> Void
        let pile: (String, [EmailMessage]) -> Void
        let archive: (EmailMessage) -> Void
        let snooze: (EmailMessage) -> Void
        let task: (EmailMessage) -> Void
        let clear: () -> Void
        let customise: () -> Void
    }
    let design: KeelDesign
    let mail: InboxMail
    let act: Do
    let widgets: () -> AnyView

    var body: some View {
        let sorted = piles
        ScrollView {
            DesignCanvas(page: .inbox, design: design, heading: heading, summary: summary, isEmpty: { empty($0) }) { b in block(b, sorted) }
                .padding(.horizontal, DS.Space.m)
            Color.clear.frame(height: 60)
        }
        .scrollIndicators(.hidden)
    }

    private var restCount: Int { mail.other.count + mail.toRead.count + mail.promos.count }
    private var heading: String { design == .plainWords ? Date().formatted(.dateTime.weekday(.wide).day().month(.wide)) : "Inbox" }
    private var summary: String {
        guard design == .clearDay else { return "" }
        if mail.threads.isEmpty { return "All clear." }
        return "\(mail.needs.isEmpty ? "Nobody needs" : mail.needs.count == 1 ? "1 needs" : "\(mail.needs.count) need") you, \(restCount) can wait"
    }

    /// Everything that doesn't need you, sorted into piles.
    private var piles: [SortedMail] {
        var map: [MailPile: [EmailMessage]] = [:]
        for e in mail.other { map[MailPile.sort(subject: e.subject, realPerson: AutoDrafts.isRealPerson(e), newsletter: false), default: []].append(e) }
        map[.newsletters] = mail.toRead + mail.promos
        return MailPile.allCases.compactMap { p in
            guard let list = map[p], !list.isEmpty else { return nil }
            return SortedMail(pile: p, mail: list)
        }
    }

    private func empty(_ b: DesignBlock) -> Bool {
        switch b {
        case .piles, .goodToKnow: restCount == 0
        default: false
        }
    }

    @ViewBuilder private func block(_ b: DesignBlock, _ sorted: [SortedMail]) -> some View {
        switch b {
        case .needs: NeedsBlock(list: mail.needs, act: act)
        case .piles: PilesBlock(piles: sorted, act: act)
        case .clearTime: ClearTimeBlock(list: mail.needs, rest: restCount, act: act)
        case .letters: LettersBlock(list: mail.needs, act: act)
        case .goodToKnow: GoodToKnowBlock(piles: sorted, act: act)
        case .widgets:
            VStack(spacing: 10) {
                widgets()
                Button("Choose widgets") { act.customise() }.font(.footnote.weight(.semibold)).frame(minHeight: 44)
            }
        default: EmptyView()
        }
    }

    static func minutes(_ e: EmailMessage) -> Int { DayMath.minutesToAnswer(characters: min(e.bodyPlain.utf8.count, 20_000)) }
}

private struct MailMenu: View {
    let mail: EmailMessage
    let act: DesignedInbox.Do
    var body: some View {
        Button { act.open(mail) } label: { Label("Open", systemImage: "envelope.open") }
        Button { act.archive(mail) } label: { Label("Done", systemImage: "checkmark") }
        Button { act.snooze(mail) } label: { Label("Later", systemImage: "clock") }
        Button { act.task(mail) } label: { Label("Make it a task", systemImage: "checklist") }
        Button { mail.isPinned.toggle(); Haptics.tap() } label: { Label(mail.isPinned ? "Unpin" : "Pin", systemImage: "pin") }
    }
}

/// People waiting on you, a card each.
private struct NeedsBlock: View {
    let list: [EmailMessage]
    let act: DesignedInbox.Do
    @Environment(\.designLook) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if list.isEmpty { QuietLine("Nobody is waiting on you.") }
            ForEach(list.prefix(8)) { e in card(e) }
            if list.count > 8 { DesignButton(title: "See all \(list.count)") { act.pile("Needs you", list) } }
            if list.count > 1 { DesignButton(title: "Go through them one at a time", icon: "rectangle.stack") { act.clear() } }
        }
    }

    private func card(_ e: EmailMessage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { act.open(e) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(InboxMail.name(e)).font(look.font(.headline)).lineLimit(1)
                        Spacer()
                        Text("\(DesignedInbox.minutes(e)) min to answer").font(look.font(.footnote)).foregroundStyle(look.soft)
                    }
                    Text(e.subject.isEmpty ? "(No subject)" : e.subject).font(look.font(.subheadline, .semibold)).lineLimit(1)
                    Text(InboxMail.gist(e)).font(look.font(.subheadline)).foregroundStyle(look.soft).lineLimit(3)
                }
                .foregroundStyle(look.ink).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 8) {
                DesignButton(title: "Reply", strong: true) { act.open(e) }
                DesignButton(title: "Make it a task") { act.task(e) }
                Spacer(minLength: 0)
                Button { act.archive(e) } label: { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(look.ink).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Done with \(InboxMail.name(e))")
            }
        }
        .padding(14)
        .background(look.card, in: .rect(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(look.line.opacity(0.7), lineWidth: 0.8))
        .contextMenu { MailMenu(mail: e, act: act) }
    }
}

private struct PilesBlock: View {
    let piles: [SortedMail]
    let act: DesignedInbox.Do
    @Environment(\.designLook) private var look

    var body: some View {
        VStack(spacing: 0) {
            ForEach(piles) { p in
                Button { act.pile(p.pile.title, p.mail) } label: {
                    HStack(spacing: 12) {
                        if !look.noIcon { Image(systemName: p.pile.icon).foregroundStyle(look.soft).frame(width: 26) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.pile.title).font(look.font(.body, .medium)).foregroundStyle(look.ink)
                            Text(names(p.mail)).font(look.font(.footnote)).foregroundStyle(look.soft).lineLimit(1)
                        }
                        Spacer()
                        Text("\(p.mail.count)").font(look.font(.subheadline, .semibold)).monospacedDigit().foregroundStyle(look.ink)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(look.soft)
                    }
                    .frame(minHeight: 56).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if p.pile != piles.last?.pile { Rectangle().fill(look.line.opacity(0.6)).frame(height: 0.7) }
            }
        }
        .padding(.horizontal, 14)
        .background(look.card, in: .rect(cornerRadius: 20))
    }
    private func names(_ list: [EmailMessage]) -> String {
        var seen: [String] = []
        for e in list.prefix(12) { let n = InboxMail.name(e); if !seen.contains(n) { seen.append(n) } }
        return seen.prefix(3).joined(separator: ", ")
    }
}

/// "9 min to clear", who it's for, and a way through.
private struct ClearTimeBlock: View {
    let list: [EmailMessage]
    let rest: Int
    let act: DesignedInbox.Do
    @Environment(\.designLook) private var look
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 88

    var body: some View {
        let top = Array(list.prefix(10))
        let total = top.reduce(0) { $0 + DesignedInbox.minutes($1) }
        let longest = Double(max(1, top.map { DesignedInbox.minutes($0) }.max() ?? 1))
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text(total == 0 ? "Clear" : "\(total)").font(.system(size: min(size, 140), weight: .bold, design: look.face)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                Text(total == 0 ? "Nobody is waiting on you" : "\(total == 1 ? "minute" : "minutes") to answer everyone").font(look.font(.title3, .semibold))
            }
            .foregroundStyle(look.ink).padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(look.fill, in: .rect(cornerRadius: 26))
            ForEach(top) { e in person(e, longest) }
            if !top.isEmpty { DesignButton(title: "Clear them", icon: "play.fill", strong: true) { act.clear() } }
            if rest > 0 { Text("\(rest) more \(rest == 1 ? "needs" : "need") nothing from you.").font(look.font(.subheadline)).foregroundStyle(look.soft) }
        }
    }

    private func person(_ e: EmailMessage, _ longest: Double) -> some View {
        Button { act.open(e) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(InboxMail.name(e)).font(look.font(.body, .semibold))
                    Text(e.subject).font(look.font(.subheadline)).foregroundStyle(look.soft)
                    Spacer(minLength: 6)
                    Text("\(DesignedInbox.minutes(e)) min").font(look.font(.footnote)).monospacedDigit()
                }
                .lineLimit(1)
                GeometryReader { g in
                    Capsule().fill(look.accent.opacity(0.8)).frame(width: max(8, g.size.width * CGFloat(Double(DesignedInbox.minutes(e)) / longest)))
                }
                .frame(height: 6).accessibilityHidden(true)
            }
            .foregroundStyle(look.ink).frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { MailMenu(mail: e, act: act) }
    }
}

/// "Two people need you. Nothing else does."
private struct LettersBlock: View {
    let list: [EmailMessage]
    let act: DesignedInbox.Do
    @Environment(\.designLook) private var look

    private var words: String {
        let people = Set(list.map { $0.from.lowercased() }).count
        if people == 0 { return "Nobody needs you right now." }
        return people == 1 ? "One person needs you. Nothing else does." : "\(DayMath.word(people)) people need you. Nothing else does."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(words).font(look.font(.largeTitle, .semibold)).foregroundStyle(look.ink)
            ForEach(list.prefix(8)) { e in letter(e) }
            if list.count > 8 { DesignButton(title: "See all \(list.count)") { act.pile("Needs you", list) } }
        }
    }

    private func letter(_ e: EmailMessage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { act.open(e) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(InboxMail.name(e)) wrote about \(e.subject.isEmpty ? "something" : e.subject).").font(look.font(.title3, .medium)).foregroundStyle(look.ink).lineLimit(3)
                    Text(InboxMail.gist(e)).font(look.font(.subheadline)).foregroundStyle(look.soft).lineLimit(3)
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 8) {
                DesignButton(title: "Reply", strong: true) { act.open(e) }
                DesignButton(title: "Make it a task") { act.task(e) }
                DesignButton(title: "Done") { act.archive(e) }
            }
        }
        .contextMenu { MailMenu(mail: e, act: act) }
    }
}

private struct GoodToKnowBlock: View {
    let piles: [SortedMail]
    let act: DesignedInbox.Do
    @Environment(\.designLook) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(piles) { p in
                Button { act.pile(p.pile.title, p.mail) } label: {
                    HStack {
                        Text(line(p.pile, p.mail)).font(look.font(.body)).foregroundStyle(look.ink).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(look.soft)
                    }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
    private func line(_ p: MailPile, _ list: [EmailMessage]) -> String {
        let n = DayMath.word(list.count)
        let one = list.count == 1
        switch p {
        case .people: return "\(n) \(one ? "note" : "notes") from people, no answer needed."
        case .receipts: return one ? "\(InboxMail.name(list[0])): \(list[0].subject)" : "\(n) receipts and orders."
        case .newsletters: return "\(n) \(one ? "newsletter" : "newsletters"), if you feel like reading."
        case .notifications: return "\(n) \(one ? "notification" : "notifications")."
        }
    }
}
