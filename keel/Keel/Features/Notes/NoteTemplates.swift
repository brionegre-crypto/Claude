import SwiftUI
import SwiftData

/// Keel's own page templates, ready to use (Notes → New → From template): meetings, content creation, planning
/// and personal. Your own templates (⋯ → Save as template) sit alongside them.
struct NoteTemplate: Identifiable {
    let id: String
    let title: String
    let icon: String
    let category: String
    let blocks: () -> [NoteBlock]

    @MainActor func create(ctx: ModelContext) -> Note {
        let n = Note(title: title.replacingOccurrences(of: "{{date}}", with: Date().formatted(date: .abbreviated, time: .omitted)), blocks: blocks())
        n.icon = NoteTemplateLibrary.emoji[id]
        ctx.insert(n)
        try? ctx.save()
        return n
    }
}

enum NoteTemplateLibrary {
    static let categories = ["Meetings", "Content creation", "Planning", "Personal"]

    private static func h(_ t: String) -> NoteBlock { NoteBlock(kind: .heading2, text: t) }
    private static func p(_ t: String) -> NoteBlock { NoteBlock(kind: .text, text: t) }
    private static func b(_ t: String = "") -> NoteBlock { NoteBlock(kind: .bullet, text: t) }
    private static func n(_ t: String = "") -> NoteBlock { NoteBlock(kind: .numbered, text: t) }
    private static func todo(_ t: String = "") -> NoteBlock { NoteBlock(kind: .todo, text: t) }
    private static func callout(_ t: String, _ icon: String = "💡") -> NoteBlock { var c = NoteBlock(kind: .callout, text: t); c.icon = icon; return c }
    private static func table(_ rows: [[String]]) -> NoteBlock { var t = NoteBlock(kind: .table, text: ""); t.rows = rows; return t }
    private static var divider: NoteBlock { NoteBlock(kind: .divider, text: "") }

    static let emoji: [String: String] = [
        "agenda": "🗓️", "oneOnOne": "🤝", "meetingNotes": "📝", "retro": "🔁", "kickoff": "🚀",
        "contentBrief": "🎯", "contentCalendar": "📅", "socialPost": "📱", "videoScript": "🎬", "podcast": "🎙️", "blogPost": "✍️", "newsletter": "📨",
        "weekly": "🧭", "project": "📌", "goals": "🏁", "decision": "⚖️", "event": "🎉",
        "journal": "📔", "gratitude": "🙏", "book": "📚", "talk": "🎤", "trip": "🧳",
    ]

    static let all: [NoteTemplate] = [
        // Meetings
        .init(id: "agenda", title: "Meeting agenda · {{date}}", icon: "list.bullet.rectangle", category: "Meetings") {
            [callout("Goal of this meeting: ", "🎯"), p("**When:** · **Where / link:** · **Who:** "),
             h("Agenda"), n("Welcome and goal (2 min)"), n("Topic 1 (owner, minutes)"), n("Topic 2 (owner, minutes)"), n("Decisions needed"), n("Next steps (5 min)"),
             h("Prep / pre-reads"), b(), h("Decisions"), b(), h("Action items"), todo("Who: what, by when")]
        },
        .init(id: "oneOnOne", title: "1:1 · {{date}}", icon: "person.2", category: "Meetings") {
            [h("How are you doing?"), b(), h("Wins since last time"), b(), h("What's in the way"), b(),
             h("Their topics"), b(), h("My topics"), b(), h("Growth & feedback"), b(), h("Action items"), todo()]
        },
        .init(id: "meetingNotes", title: "Meeting notes · {{date}}", icon: "note.text", category: "Meetings") {
            [p("**Attendees:** "), h("Notes"), b(), h("Decisions"), b(), h("Action items"), todo(), h("Follow-up date"), p("")]
        },
        .init(id: "retro", title: "Retrospective · {{date}}", icon: "arrow.triangle.2.circlepath", category: "Meetings") {
            [h("What went well"), b(), h("What didn't"), b(), h("What we learned"), b(), h("What we'll change"), todo()]
        },
        .init(id: "kickoff", title: "Project kickoff", icon: "flag", category: "Meetings") {
            [callout("Why this project, in one sentence: ", "🚀"), h("Goals and success measures"), b(), h("Scope"), p("**In:** "), p("**Out:** "),
             h("Team and roles"), table([["Person", "Role", "Responsible for"], ["", "", ""]]), h("Milestones"), table([["Milestone", "Date", "Owner"], ["", "", ""]]),
             h("Risks"), b(), h("Next steps"), todo()]
        },

        // Content creation
        .init(id: "contentBrief", title: "Content brief", icon: "scope", category: "Content creation") {
            [callout("One idea this piece gets across: ", "🎯"), p("**Audience:** "), p("**Platform & format:** "), p("**Goal (watch time, saves, sign-ups…):** "),
             h("Hook (first 3 seconds / first line)"), b(), h("Key points"), n(), n(), n(), h("Call to action"), p(""),
             h("References & examples"), b(), h("Checklist"), todo("Script / draft"), todo("Visuals / B-roll"), todo("Caption & hashtags"), todo("Thumbnail / cover"), todo("Schedule")]
        },
        .init(id: "contentCalendar", title: "Content calendar", icon: "calendar", category: "Content creation") {
            [p("Plan the month: one row per post. Status: Idea → Drafting → Ready → Scheduled → Posted."),
             table([["Date", "Platform", "Topic / hook", "Format", "Pillar", "Status"],
                    ["", "Instagram", "", "Reel", "", "Idea"], ["", "TikTok", "", "Video", "", "Idea"], ["", "YouTube", "", "Long-form", "", "Idea"],
                    ["", "LinkedIn", "", "Post", "", "Idea"], ["", "Newsletter", "", "Email", "", "Idea"]]),
             h("Content pillars"), b("Pillar 1: "), b("Pillar 2: "), b("Pillar 3: "), h("Ideas backlog"), b()]
        },
        .init(id: "socialPost", title: "Social post", icon: "iphone", category: "Content creation") {
            [p("**Platform:** · **Post date:** "), h("Hook"), p(""), h("Body"), p(""), h("Call to action"), p(""), h("Caption"), p(""), h("Hashtags"), p(""),
             h("Visual"), b("Format: "), b("Cover text: "), todo("Posted")]
        },
        .init(id: "videoScript", title: "Video script", icon: "video", category: "Content creation") {
            [p("**Length:** · **Platform:** "), h("Hook (0–3 s)"), p(""), h("Setup (why watch)"), p(""), h("Main points"), n(), n(), n(),
             h("Payoff"), p(""), h("Call to action"), p(""), h("Shot list / B-roll"), todo(), h("On-screen text"), b()]
        },
        .init(id: "podcast", title: "Podcast episode", icon: "mic", category: "Content creation") {
            [p("**Episode #:** · **Guest:** · **Record date:** "), h("Intro"), p(""), h("Questions / segments"), n(), n(), n(), h("Key takeaways"), b(),
             h("Show notes & links"), b(), h("Publishing"), todo("Edit"), todo("Thumbnail"), todo("Show notes"), todo("Clips for social")]
        },
        .init(id: "blogPost", title: "Blog post", icon: "doc.richtext", category: "Content creation") {
            [p("**Working title:** · **Target keyword:** "), h("Outline"), n("Intro: the problem"), n("Point 1"), n("Point 2"), n("Point 3"), n("Conclusion and call to action"),
             h("Draft"), p(""), h("Before publishing"), todo("Meta description"), todo("Images with alt text"), todo("Internal links"), todo("Proofread")]
        },
        .init(id: "newsletter", title: "Newsletter · {{date}}", icon: "envelope.open", category: "Content creation") {
            [p("**Subject line:** · **Preview text:** "), h("Opening"), p(""), h("Main story"), p(""), h("Quick hits"), b(), b(), h("Call to action"), p(""), todo("Send test"), todo("Schedule")]
        },

        // Planning
        .init(id: "weekly", title: "Weekly plan · {{date}}", icon: "calendar.day.timeline.left", category: "Planning") {
            [h("This week's 3 big things"), n(), n(), n(), h("Meetings & deadlines"), b(), h("Must-dos"), todo(), h("Nice-to-dos"), todo(),
             h("End of week: how did it go?"), p("")]
        },
        .init(id: "project", title: "Project plan", icon: "pin", category: "Planning") {
            [callout("The outcome, and how we'll know it's done: ", "📌"), h("Milestones"), table([["Milestone", "Due", "Status"], ["", "", "Not started"]]),
             h("Tasks"), todo(), h("Resources & links"), b(), h("Notes"), p("")]
        },
        .init(id: "goals", title: "Goals for the quarter", icon: "target", category: "Planning") {
            [h("Objective 1"), b("Key result: "), b("Key result: "), h("Objective 2"), b("Key result: "), b("Key result: "), h("What I'll stop doing"), b(), h("Monthly check-ins"), todo("Month 1"), todo("Month 2"), todo("Month 3")]
        },
        .init(id: "decision", title: "Decision", icon: "scale.3d", category: "Planning") {
            [p("**Decide by:** · **Who decides:** "), h("The question"), p(""), h("Options"), table([["Option", "Pros", "Cons"], ["", "", ""], ["", "", ""]]),
             h("Decision and why"), p(""), h("What would make us revisit it"), p("")]
        },
        .init(id: "event", title: "Event plan", icon: "party.popper", category: "Planning") {
            [p("**Date:** · **Place:** · **Budget:** "), h("Guests"), b(), h("To book"), todo("Venue"), todo("Food"), todo("Invites"), h("Run of show"), table([["Time", "What", "Who"], ["", "", ""]]), h("Day-of checklist"), todo()]
        },

        // Personal
        .init(id: "journal", title: "Journal · {{date}}", icon: "book", category: "Personal") {
            [h("How I feel"), p(""), h("What happened"), p(""), h("What I'm grateful for"), b(), h("Tomorrow, one thing"), todo()]
        },
        .init(id: "gratitude", title: "Gratitude · {{date}}", icon: "heart", category: "Personal") {
            [p("Three things I'm grateful for today:"), n(), n(), n(), h("Someone to thank"), p("")]
        },
        .init(id: "book", title: "Book notes", icon: "books.vertical", category: "Personal") {
            [p("**Author:** · **Finished:** · **Rating:** "), h("The big idea"), p(""), h("Favourite quotes"), NoteBlock(kind: .quote, text: ""), h("What I'll do differently"), todo()]
        },
        .init(id: "talk", title: "Talk outline", icon: "person.wave.2", category: "Personal") {
            [p("**Audience:** · **Length:** · **Date:** "), callout("The one thing they should remember: ", "🎤"), h("Opening story"), p(""),
             h("Points"), n(), n(), n(), h("Closing and application"), p(""), h("Notes & references"), b()]
        },
        .init(id: "trip", title: "Trip plan", icon: "airplane", category: "Personal") {
            [p("**Dates:** · **Where:** "), h("Getting there"), b(), h("Where we're staying"), b(), h("Plans by day"), table([["Day", "Morning", "Afternoon", "Evening"], ["", "", "", ""]]), h("Packing"), todo("Passport / ID"), todo("Chargers"), todo()]
        },
    ]
}

/// Notes → New → From template: Keel's templates by kind, then yours.
struct NoteTemplateMenu: View {
    let mine: [Note]
    var useMine: (Note) -> Void
    var useBuiltIn: (NoteTemplate) -> Void
    var body: some View {
        Menu("From template", systemImage: "doc.on.doc") {
            ForEach(NoteTemplateLibrary.categories, id: \.self) { cat in
                Menu(cat) {
                    ForEach(NoteTemplateLibrary.all.filter { $0.category == cat }) { t in
                        Button(t.title.replacingOccurrences(of: " · {{date}}", with: ""), systemImage: t.icon) { useBuiltIn(t) }
                    }
                }
            }
            if !mine.isEmpty {
                Section("Your templates") {
                    ForEach(mine) { t in Button(t.title) { useMine(t) } }
                }
            }
        }
    }
}
