import SwiftUI
import UserNotifications

/// What Keel can do, explained in plain language. Shown as a welcome tour on first launch,
/// and anytime from Settings → How Keel works.
struct GuideSection: Identifiable {
    let id = UUID()
    let icon: String
    let color: Color
    let title: String
    let summary: String
    let tips: [String]
    /// Where it sits in the guide (sections written before chapters existed are placed by title).
    var chapter: GuideChapter? = nil

    var place: GuideChapter { chapter ?? GuideChapter.byTitle[title] ?? .yours }
}

/// The guide's chapters, in the order you'd learn Keel.
enum GuideChapter: String, CaseIterable, Identifiable {
    case basics, day, mail, time, tasks, routines, notes, body, voice, ai, everywhere, yours
    var id: String { rawValue }
    var title: String {
        switch self {
        case .basics: "Start here"; case .day: "Today & your day"; case .mail: "Email"; case .time: "Calendar & time"
        case .tasks: "Tasks & promises"; case .routines: "Routines, habits & focus"; case .notes: "Notes & meetings"
        case .body: "Body, food & health"; case .voice: "Keel Voice & the keyboard"; case .ai: "AI, Claude & privacy"
        case .everywhere: "Watch, Mac, widgets & Siri"; case .yours: "Make it yours"
        }
    }
    var blurb: String {
        switch self {
        case .basics: "The tabs, the Log button, where your information comes from, and getting help."
        case .day: "Today, Compass, planning, check-ins and the hard days."
        case .mail: "Inbox, Needs you, replies in your voice and the power tools."
        case .time: "Calendar, planning the week, scheduling and where time went."
        case .tasks: "Tasks (the same as Apple Reminders), promises and projects."
        case .routines: "Routines on the Voyage, Reminders lists as routines, habits and focus."
        case .notes: "Pages, databases, linked notes and AI meeting notes."
        case .body: "Recovery, food, medications, workouts and records."
        case .voice: "Dictation that writes like you, in Keel and in every app."
        case .ai: "Apple Intelligence, Claude and the other AIs, Autopilot and privacy."
        case .everywhere: "Apple Watch, Mac, iPad, widgets, Live Activities and Siri."
        case .yours: "Looks, layout, text size, templates and moving your stuff in."
        }
    }
    var icon: String {
        switch self {
        case .basics: "map.fill"; case .day: "sun.max.fill"; case .mail: "tray.fill"; case .time: "calendar"
        case .tasks: "checklist"; case .routines: "sailboat.fill"; case .notes: "note.text"; case .body: "heart.fill"
        case .voice: "waveform"; case .ai: "lightbulb"; case .everywhere: "applewatch"; case .yours: "paintpalette.fill"
        }
    }
    var color: Color {
        switch self {
        case .basics: .indigo; case .day: .orange; case .mail: .blue; case .time: .red; case .tasks: .green
        case .routines: .teal; case .notes: .yellow; case .body: .pink; case .voice: .purple; case .ai: .cyan
        case .everywhere: .gray; case .yours: .brown
        }
    }

    static let byTitle: [String: GuideChapter] = [
        "How Keel fits together": .basics,
        "Today": .day, "Compass & your AI coach": .day, "Make Today yours": .day, "Goals & life areas": .day,
        "Weekly review": .day, "Odyssey plan": .day, "Daily check-in": .day, "Daily log & breathing": .day,
        "Plan your day": .day, "When it's all too much": .day, "Morning briefing & meeting prep": .day,
        "Sales & promos stay out of your way": .mail, "Smart Inbox": .mail, "Inbox": .mail, "Smarter email": .mail,
        "Replies in your voice": .mail, "Email power tools": .mail, "Screener & keep in touch": .mail,
        "Conversations & bulk actions": .mail, "Reading, translation & backup": .mail, "Found in your email": .mail,
        "Snippets & digest": .mail,
        "Calendar": .time, "Time audit & ideal week": .time, "Auto-schedule & focus rounds": .time,
        "Scheduling from email": .time, "Plan the week & statistics": .time, "Trips & catch up": .time,
        "Time to leave & pinned tasks": .time, "Shared calendars & habit library": .time,
        "Tasks": .tasks, "Promises": .tasks, "Dread Radar": .tasks, "Location reminders": .tasks,
        "Task power tools": .tasks, "Projects & sorting": .tasks,
        "Habit stacks": .routines, "Focus & shutdown": .routines, "Focus Forecast": .routines, "Save Points": .routines,
        "Focus Room (body doubling)": .routines, "Routines with timers": .routines, "Momentum & achievements": .routines,
        "Weather & focus history": .routines,
        "Notes workspace": .notes, "Smart notes organizing": .notes, "Brain map": .notes, "Meeting autopilot": .notes,
        "AI meeting notes": .notes, "Read later": .notes, "Vision board, folders & people": .notes, "Linked & daily notes": .notes,
        "Food, like a premium health app": .body, "Food scanner & your diet": .body, "Nutrition & Apple Health": .body,
        "Medications": .body,
        "Autopilot": .ai, "Keel Memory & Talk to Keel": .ai, "Ask Keel & Siri": .ai, "Privacy lock": .ai,
        "Connected apps": .ai, "AI & privacy": .ai,
        "Widgets & Live Activity": .everywhere, "Interactive widgets": .everywhere, "Apple Watch": .everywhere,
        "Move to Keel": .yours, "Text size & Display Zoom": .yours, "Make it yours": .yours,
        "Countdowns, boards & undo": .yours, "Search, templates & places": .yours,
    ]
}

enum Guide {
    static let sections: [GuideSection] = [
        GuideSection(icon: "map.fill", color: DS.Palette.accent, title: "How Keel fits together",
                     summary: "Five tabs for your day, one + for anything, and Compass for every other tool.",
                     tips: ["Today: what's happening now, your next step, and anything you just shared to Keel.",
                            "Inbox, Calendar, Tasks and Notes: your mail, time, to-dos (the same as Apple Reminders) and pages. Body has your health.",
                            "The + button captures anything (task, event, note, reminder). It steps aside while you type; hold it to move or hide it.",
                            "Compass (the grid button on Today) holds every other tool, grouped by what you need: Ask & coach, Get going, Calm down, Stay on top, Body & health, Second brain, Look back, Think ahead and Your people.",
                            "The ? on each screen explains that screen. Hold it to take this tour again."]),
        GuideSection(icon: "dock.rectangle", color: .indigo, title: "The tabs and the Log button",
                     summary: "Everything starts from the bar at the bottom: your tabs, and the red Log button in the middle.",
                     tips: ["The tabs are Today, Inbox, Calendar (called Chart in the nautical looks), Tasks and Notes.",
                            "Log (the red button): tap and type one line. Keel works out whether it's a task, an event, a note, a reminder or a meal (\"lunch with Sam Thursday 1pm\" becomes an event). Hold it to say it instead.",
                            "The bar gets out of the way: it hides while you type and on screens you've opened from a tab, so buttons at the bottom are never covered. Go back and it returns.",
                            "Change the menu bar (any tool can be in it): any page's gear → Menu bar, or hold a page in the bar. The floating bar can be turned off there too.",
                            "Body, Focus, Habits, Routines and every other tool live in Compass (the ⊞ button on Today), and in search."],
                     chapter: .basics),
        GuideSection(icon: "arrow.triangle.2.circlepath", color: .indigo, title: "Where your information comes from",
                     summary: "Keel brings in what you already use. It doesn't make you start over.",
                     tips: ["Email: the accounts you add in Settings → Accounts (Gmail, iCloud, Outlook and others).",
                            "Calendar: your Apple Calendar, including Google and Outlook calendars added to your iPhone.",
                            "Tasks are Apple Reminders. A task added in Keel shows in Reminders and the other way round, lists included.",
                            "Health: Apple Health (sleep, heart, workouts, steps) for Body, recovery and food.",
                            "People: your Contacts. Notes, routines, habits and everything else live in Keel and sync through your iCloud to your iPad and Mac.",
                            "Most of the thinking happens on this iPhone. Anything sent to an AI service is only sent if you connected one (see AI, Claude & privacy)."],
                     chapter: .basics),
        GuideSection(icon: "questionmark.circle.fill", color: .indigo, title: "Getting help",
                     summary: "Three ways to find out how anything works.",
                     tips: ["The gear at the top right of a page → Help explains that page.",
                            "Settings → Help: How do I… has step-by-step answers you can search in your own words (\"stop emails about sales\").",
                            "Ask Keel (Compass → Ask & coach) answers questions about the app and about your own day.",
                            "Keel status (in Help) checks that mail, calendar, Reminders, Health and AI are connected and says what to fix."],
                     chapter: .basics),
        GuideSection(icon: "sun.max.fill", color: .orange, title: "Today",
                     summary: "Your day on one screen, with one clear next step.",
                     tips: ["“Just One Thing” picks your best next task from your energy, deadlines and free time.",
                            "Set your energy (Low battery / Steady / Locked in) and the suggestion adapts.",
                            "“Plan my day” builds a time-blocked plan with Apple Intelligence.",
                            "“Reset my day” moves overdue tasks to tomorrow with no guilt.",
                            "Tap the little calendar on a task to change its day or time, right from Today.",
                            "Hold anything on Today for more (right-click on a Mac). A task: start, tick a step, get a reminder, move or change it. An event: join, directions, running late, move it. Free time: put a task or event there. A card or a heading: move it or hide it.",
                            "🧠 Brain dump: ramble or dictate everything in your head. Apple Intelligence sorts it into tasks with dates, calendar events, notes and a worry list, and you review before saving."]),
        GuideSection(icon: "square.grid.2x2.fill", color: .indigo, title: "Compass & your AI coach",
                     summary: "Tell Compass how your brain feels and it suggests the right tools. Your AI is at the top.",
                     tips: ["Ask & coach: Ask Keel anything, a weekly Coach check-in, Ask about your body, notes or inbox, and Done for you (prepared overnight).",
                            "Each group shows its top tools; Show all reveals the rest. Search finds any tool by what you need (\"sleep\", \"money\", \"stuck\").",
                            "Shared something to Keel from Safari, Notes or Photos? It shows at the top of Today until you open it, make it a task or mark it done.",
                            "A daily affirmation sits on Today. Tap it for another; turn it off from Today's menu or the card's own menu."]),
        GuideSection(icon: "figure.run", color: .orange, title: "Training",
                     summary: "Plan it, record it, and know when to go again.",
                     tips: ["Record workouts live on Apple Watch: open Keel → Workout. Heart rate, zone and today's Swell update as you go.",
                            "Body → Look closer opens a page each for recovery, sleep, vital signs, stress and water, on iPhone and Mac.",
                            "On Apple Watch, Strength logs each set with the crown and times your rest, with or without your iPhone.",
                            "On Apple Watch, Body has recovery, sleep, stress and vital signs, and Water logs a drink in one tap.",
                            "More than 1,300 exercises. Tap ⓘ on one for how to do it.",
                            "Personal records, a training calendar, interval workouts and rucking are in Body → Everything in Body.",
                            "Recovery time shows about when you'll be ready for another hard session. Muscular load compares this week's lifting with your usual.",
                            "Weekly plan holds two or three goals and keeps count for you."]),
        GuideSection(icon: "fork.knife", color: .green, title: "Food, like a premium health app",
                     summary: "Search with pictures as you type, snap your plate, and see calories, protein, carbs and fat at a glance.",
                     tips: ["Body → Food → Log food: your usual foods come first; type several at once (\"2 eggs, toast and a latte\").",
                            "Say your whole day at once: \"eggs at 8, chicken salad for lunch, pizza around 7pm\". Each meal goes in at its own time.",
                            "Calories show as a likely range. Answer the one question on the card and it narrows; answer the same way twice and Keel stops asking.",
                            "Made a big pot? Log your bowl and say how many portions are left: one tap logs the next one.",
                            "Missed a meal? The Food page asks once. Tap Light, My usual or Big for a rough log, or Didn't eat.",
                            "Meal planning, on the same page: say what you feel like eating, answer a few questions, pick your dishes. Recipes and the shopping list fit the number of people.",
                            "Snap meal names each food on your iPhone; with your own AI key, Sharper read estimates every portion.",
                            "Barcodes and labels are checked against your diet guide. Biological age shows instantly and refreshes in the background."]),
        GuideSection(icon: "tag.fill", color: .orange, title: "Sales & promos stay out of your way",
                     summary: "Store offers, discounts and cold sales pitches sort themselves into their own Sales & promos tab.",
                     tips: ["They never count as Needs you, and Keel never drafts replies to them or to no-reply addresses.",
                            "People you've written back to are never treated as a pitch."]),
        GuideSection(icon: "slider.horizontal.3", color: .gray, title: "Make Today yours",
                     summary: "Your cards, your order.",
                     tips: ["Tap Add to Today at the bottom of the page to put anything on it, or Edit page to move and remove. Turn off cards you don't need, or switch off Automatic order and drag cards into your own order.",
                            "The ⊞ button opens the Compass. Tap how your brain is right now (scattered, stuck, overwhelmed, ready or low) and it suggests three tools, each with the reason. With nothing picked, it suggests tools for the time of day.",
                            "Below, every tool is grouped by what you want to do: Get going, Calm down, Stay on top, Look back, Think ahead, Your people, and Ask & capture. Tiles show live numbers, like bills due this week, people waiting on you or your focus window.",
                            "Search the Compass in your own words, like “anxious” or “where was I”. Tools you use often appear under Lately.",
                            "Needs you shows only emails from real people waiting on you. Codes, alerts, receipts and newsletters stay out, and each card has Reply, Task and Done."]),
        GuideSection(icon: "gearshape.2", color: DS.Palette.accent, title: "Autopilot",
                     summary: "Keel does the prep. You just say yes.",
                     tips: ["After every sync Keel looks across your email, calendar, tasks, promises and bills and prepares actions: replies already drafted, newsletters to clear, an overbooked day rebalanced, focus time found for a deadline, a slipping task split into steps, promises and bills made into tasks, and notes started for tomorrow's meetings.",
                            "It also proposes: unsubscribing in one go from senders you never read (and archiving their old mail), moving your own events that clash with a meeting to the next free gap, tasks people asked you for in email that aren't on your list yet, and turning repeating tasks into habits (from the habit library when one fits) so they get streaks instead of going overdue.",
                            "Nothing happens until you tap. Edit any reply first, or dismiss what you don't want; dismissed ideas never come back.",
                            "Find it at the top of Today, in Today → ⊞ → Autopilot, and on Apple Watch. Turn it off in Settings → AI & Privacy."]),
        GuideSection(icon: "brain.fill", color: .pink, title: "Keel Memory & Talk to Keel",
                     summary: "An assistant that knows you, and that you can just talk to.",
                     tips: ["Tell Ask Keel things like “Remember that my manager is Dana” or “I'm sharpest before noon”. Every plan, draft and answer uses them.",
                            "See, edit or forget everything in Settings → AI & Privacy → What Keel Knows. It never leaves your iPhone.",
                            "Today → ⊞ → Talk to Keel: a hands-free conversation. Speak, pause, and Keel answers out loud and listens again. Say “that's all” to finish."]),
        GuideSection(icon: "tray.2.fill", color: .blue, title: "Smart Inbox",
                     summary: "People first, everything else in its place.",
                     tips: ["Four tabs: Priority (real people, deadlines, invites), Updates (receipts, alerts, shipping), Newsletters, and ⚡ Quick wins (replies that take about 2 minutes).",
                            "Mail is grouped by Today, Yesterday, This week and Older. Updates and newsletters fold into one row per sender.",
                            "Chips show what matters at a glance: due dates, how long someone has waited, invites, attachments and quick wins.",
                            "Keel learns: senders you open and reply to rise to Priority; senders you archive unread sink to Updates. Long-press an email → Mark Sender as VIP to keep someone on top.",
                            "Batched delivery (Settings → Mail → Batched Delivery) holds non-urgent mail until set times. VIPs and urgent mail come straight through.",
                            "Notifications only for VIPs and urgent mail, never newsletters or promos (Settings → Mail)."]),
        GuideSection(icon: "tray.full.fill", color: DS.Palette.accent, title: "Inbox",
                     summary: "Gmail, Outlook and iCloud in one inbox, sorted by AI.",
                     tips: ["Mail is sorted into Important, Actionable, Calendar, Updates, Newsletters and Promotions.",
                            "Swipe right: make a task, snooze, or star. Swipe left: done or trash.",
                            "Tap a reply chip (“Yes, sounds good”) and AI drafts the reply for you.",
                            "Tracking images are blocked until you tap “Load images”.",
                            "Search finds mail on your phone; press Search to look through all your mail.",
                            "Sending gives you 5 seconds to undo."]),
        GuideSection(icon: "calendar", color: .teal, title: "Calendar",
                     summary: "Every calendar on your iPhone, with your tasks alongside.",
                     tips: ["Shows Apple Calendar, Google, Outlook and every other calendar on this iPhone; edits sync both ways.",
                            "Tap an empty time to add an event. Long-press and drag to move one.",
                            "Tasks with a time appear as pills; tap the circle to complete them.",
                            "The layout button at the top left has seven: Clear week, Time left, Plain words, Month map, Drop it in, Day ring and Original.",
                            "Use the filter button to choose calendars or hide tasks."]),
        GuideSection(icon: "checklist", color: .green, title: "Tasks",
                     summary: "Smart tasks that sync both ways with Apple Reminders.",
                     tips: ["Reminders are Time Sensitive: they pop up right away, stay on your Lock Screen and come through Focus. If they're quiet, open iOS Settings → Notifications → Keel and turn on Time Sensitive Notifications (Settings → Notifications in Keel has a shortcut).",
                            "Type naturally: “Gym every Mon 7am !high #health ~Personal”.",
                            "Repeating tasks move to their next date when you check them off.",
                            "Alerts have Complete and Snooze buttons right on the notification.",
                            "“Break into tiny steps” turns a big task into 2–10 minute steps.",
                            "Smart lists: Today, Next 7 Days, Inbox, Matrix (what's urgent vs important), Completed.",
                            "Changes in Apple Reminders show up in Keel within seconds, and the other way round."]),
        GuideSection(icon: "hand.raised.fingers.spread.fill", color: .pink, title: "Promises",
                     summary: "Keel remembers what you promised people in email.",
                     tips: ["When you write “I'll send it Friday”, Keel tracks it for you.",
                            "Find them under Tasks → ✋, or on Today when one is due.",
                            "Tap a promise for a one-tap follow-up email."]),
        GuideSection(icon: "note.text", color: .yellow, title: "Notes workspace",
                     summary: "Pages, blocks and databases, all in one place.",
                     tips: ["Type / in any line for blocks: headings, to-dos, bullets, numbers, toggles, callouts, quotes, code, tables, dividers, images, bookmarks and sub-pages.",
                            "Markdown shortcuts work as you type: “- ” bullets, “[] ” to-dos, “1. ” numbers, “# ” headings, “> ” quotes. Return starts the next block.",
                            "Nest anything: tap the indent buttons above the keyboard. Nested lists number 1. a. i., and Return inside a toggle writes inside it. Close a toggle to hide everything nested in it.",
                            "Select text and use the keyboard bar for bold, italic, highlight, code and links. Type @ to mention a page, a person or a date.",
                            "Long-press any block to turn it into another type, color it, make it a task, improve it with AI, duplicate or move it.",
                            "Pages nest inside pages. Notes shows them as a tree, with Favorites at the top. Add an icon and a cover to any page.",
                            "Databases: + → Database gives you pages with properties (status, dates, tags…) as a table, board, calendar, gallery, list, timeline or chart, or a form to fill in, with sorting and filters. Drag cards between board columns.",
                            "The lightbulb on any page: continue writing, summarize, ask the page a question, or turn its to-dos into tasks.",
                            "“Meeting notes for next event” fills in the time and attendees."]),
        GuideSection(icon: "link", color: .purple, title: "Habit stacks",
                     summary: "Tiny habits chained to things you already do.",
                     tips: ["“After I pour my coffee → take meds → drink water.”",
                            "Stacks can start after a calendar event ends, like your standup.",
                            "Long-press a habit → Complete from Apple Health to tick it off automatically when you hit your steps, exercise or mindful minutes.",
                            "Turn on Break Reminders in Settings → Focus for quiet nudges to stand, drink water and rest your eyes. They skip focus sessions.",
                            "Missed a day? Grace days (◇) keep your streak alive."]),
        GuideSection(icon: "moon.zzz.fill", color: .indigo, title: "Focus & shutdown",
                     summary: "Protected time for deep work, and a clean end to your day.",
                     tips: ["Tap the Focus bar above the tabs to start a session.",
                            "Soft hides your inbox; Shield and Locked can also block distracting apps.",
                            "You get a heads-up 5 minutes before the end, and a check-in if you hyperfocus past it.",
                            "The Shutdown ritual closes open loops so your brain can rest."]),
        GuideSection(icon: "target", color: .red, title: "Goals & life areas",
                     summary: "A theme for your year, and a few goals for each part of your life.",
                     tips: ["Open Goals from the ⊞ menu on Today.",
                            "Write why each goal matters; Keel shows it on that goal's tasks when motivation dips.",
                            "Link tasks to a goal and watch its ring fill up."]),
        GuideSection(icon: "chart.bar.doc.horizontal", color: .purple, title: "Weekly review",
                     summary: "Ten minutes on Sunday to look back and plan ahead.",
                     tips: ["Your week, recapped: what you finished, what slipped and the likely reason, and who's waiting on a reply or a promise from you.",
                            "Suggest a plan spreads slipped and upcoming tasks across next week, no more than three a day. Approve plan moves them to their days and pins the ★ top three to Today.",
                            "A Sunday 5 PM notification opens the recap straight away.",
                            "See tasks done, hours focused, habit check-ins and promises kept.",
                            "Rate how tasks felt (🎈 play, 💪 power, 🤝 people, 🪫 drained) to learn what gives you energy.",
                            "Your top 3 for next week become Monday tasks automatically."]),
        GuideSection(icon: "bubble.left.and.text.bubble.right.fill", color: .mint, title: "Ask Keel & Siri",
                     summary: "Talk to Keel in plain language. It can look things up and take action.",
                     tips: ["Ask everything (Compass) answers from your notes, meetings, email, tasks and calendar, on this device. It checks figures and names against your own words, shows its sources, and takes follow-up questions. “Search the web” looks further, and shows you the words before they're sent.",
                            "Open Ask Keel from the ⊞ menu on Today, or say “Hey Siri, ask Keel …”.",
                            "Try: “What's on today?”, “Add call the bank tomorrow 10am”, “Start a 25 minute focus”.",
                            "Siri also knows: “Complete Gym in Keel”, “Check my inbox in Keel”, “What's next on my calendar in Keel”."]),
        GuideSection(icon: "rectangle.3.group.fill", color: .blue, title: "Widgets & Live Activity",
                     summary: "Keel on your Home Screen and Lock Screen.",
                     tips: ["Long-press the Home Screen → Edit → Add Widget → Keel.",
                            "“Just One Thing” and “Next Event” come in Home and Lock Screen sizes.",
                            "During focus, a countdown appears on the Lock Screen and in the Dynamic Island."]),
        GuideSection(icon: "envelope.badge.shield.half.filled", color: .orange, title: "Smarter email",
                     summary: "Spend less time in your inbox.",
                     tips: ["Keel notices senders you never open and offers to unsubscribe at the top of Inbox. Review them all at once, or tap Keep to never be asked about that sender again.",
                            "Unsubscribe from a newsletter in one tap; Keel archives everything it already sent you.",
                            "When sending, choose “Remind me if no reply”. If they don't answer, Keel nudges you to follow up.",
                            "See everyone you're waiting on under Inbox → Awaiting reply.",
                            "Send later: hold the send button to pick a time. See and change scheduled emails with the clock icon in Inbox.",
                            "Smart replies: important emails show reply ideas written for that message. Tap one and Keel drafts it.",
                            "Rules: long-press an email → Create Rule to auto-archive, star, file or turn future mail into tasks. Manage them in Settings → Mail → Rules."]),
        GuideSection(icon: "bolt.horizontal.circle.fill", color: .blue, title: "Replies in your voice",
                     summary: "Drafts that sound like you, and a quick way to clear what's waiting.",
                     tips: ["Keel learns your usual greeting, sign-off, length and tone from mail you send. AI drafts then match it. See what it learned in Settings → Mail → What Keel Learned.",
                            "Offer my times: one tap in any email writes a reply with your free slots from your calendar.",
                            "Clear 5 quick replies (Inbox → ⋯, or the Quick wins tab): one email at a time with reply ideas. Send, Done or Skip, then the next. Five emails in a few minutes."]),
        GuideSection(icon: "wrench.and.screwdriver.fill", color: .indigo, title: "Email power tools",
                     summary: "Templates, send-as addresses and precise search.",
                     tips: ["Templates: tap the ＋ text button while writing. Fill-ins like {name}, {company}, {date} and {subject} are filled in for you, and {me} uses your name from Settings → Mail.",
                            "Make your own blanks: any word in braces, like {amount} or {due date}, is asked for each time you insert the template, with a live preview.",
                            "Send as an alias: add addresses in Settings → Mail Accounts → an account → Send As. Pick one in From. Replies go out from the address the email was sent to.",
                            "Search operators in Inbox: from:sam, to:alex, subject:invoice, has:attachment, is:unread, is:vip, after:friday, before:2026-11-01, newer_than:7d, in:archive, \"exact phrase\" and -word. Mix them with plain words.",
                            "Tap the empty search bar to see every operator; filters show as chips above the results. Press Search to look through all your mail on the server too."]),
        GuideSection(icon: "chart.pie.fill", color: .green, title: "Time audit & ideal week",
                     summary: "See where your hours really go, and design the week you want.",
                     tips: ["Start a timer from Time audit, or let Keel count your focus sessions and calendar events.",
                            "Sketch your ideal week (deep work, workouts, family time) and compare it with reality.",
                            "“Plan my day” follows your ideal week where your calendar allows.",
                            "Block your ideal week onto your calendar in one tap."]),
        GuideSection(icon: "waveform.path.ecg", color: .indigo, title: "Focus Forecast",
                     summary: "When your brain is likely sharpest today, and what to put there.",
                     tips: ["Today → ⊞ → Focus forecast. Tell Keel which medications help you focus and roughly how long they last for you (short-acting, long-acting or custom).",
                            "Keel combines your dose time (logged or scheduled), last night's sleep, the time of day and when your past focus sessions went well into an hour-by-hour curve.",
                            "Your best window shows on Today with your hardest task. Put it in your window in one tap. Meetings that eat your best time are flagged, and the low point is marked for email and admin.",
                            "When the window opens, you get a notification (and a tap on Apple Watch) with your top task. The watch shows today's window too.",
                            "It's a forecast from your own patterns, not medical advice, and it stays on this iPhone."]),
        GuideSection(icon: "square.and.arrow.down.on.square.fill", color: .blue, title: "Move to Keel",
                     summary: "Bring everything from your old notes app, structure and all.",
                     tips: ["Settings → Data → Move to Keel, Notes → ✏️ → Import, or the Compass. Drop in a .zip, a folder or files and Keel recognises where they came from.",
                            "Notion: Sign in with Notion and tap Select all to bring the whole workspace: every page, sub-page, database, image and link. Big workspaces show the time left, and if you leave, the import picks up where it stopped. You can also use an integration secret, or upload an export (zips inside zips are fine).",
                            "Obsidian vaults keep [[links]], embeds, callouts, properties and folders. Evernote .enex keeps images, to-dos, tags and dates. Google Keep, Bear, TextBundle, Markdown, text, HTML and CSV work too. Apple Notes: share notes to Keel.",
                            "Before anything is saved you see what was found: pages, databases, rows, images, links and anything you already have. Choose a folder, skip duplicates, and optionally turn unchecked to-dos into tasks.",
                            "Formatting comes across as it was: nested lists and their numbering (1. a. i.), toggles with everything inside them, text and background colours, highlights, bold, italic, underline, strikethrough, code, callouts with their colour and icon, quotes, tables, line breaks inside paragraphs, blank-line spacing, page icons and covers.",
                            "Links between pages still work afterwards, databases keep their columns, and every import can be undone in one tap from Your imports."]),
        GuideSection(icon: "barcode.viewfinder", color: .green, title: "Food scanner & your diet",
                     summary: "Scan it, and know right away if it fits your plan.",
                     tips: ["Today → ⊞ → Eat well → Scan food. Point the camera at a barcode and Keel checks the ingredients against your diet guide: 🟢 go for it, 🟡 sometimes or check the label, 🔴 skip it, with the exact ingredient and the reason.",
                            "Red means soy in any form (including vegetable oil and soy lecithin), artificial dyes, artificial sweeteners, sorbitol or maltitol, pork or shellfish [Lev 11], refined sugar in the first five ingredients, or more than 10 g of added sugar. Yellow covers natural flavors, honey and maple, erythritol, gums, gelatin, seed oils and over 200 mg caffeine.",
                            "Not a green? “Grab this instead” suggests approved picks from the same part of your guide.",
                            "Not in the database? Switch to Label and hold the ingredients and nutrition panel up to the camera. Keel reads it and adds the product.",
                            "Every product you scan is saved to your Food library, checked there first next time (even offline), and keeps any call you make yourself with “I checked it myself”.",
                            "Log a meal by describing it. Apple Intelligence estimates calories and protein on your iPhone."]),
        GuideSection(icon: "fork.knife.circle.fill", color: .green, title: "Nutrition & Apple Health",
                     summary: "The numbers that matter for focus, shared with Health.",
                     tips: ["Food today shows protein (from your weight in Health), fiber, and an added-sugar ceiling, plus what you ate with its 🟢🟡🔴.",
                            "Brain foods tracks your guide's priorities: oily fish 2–3 times a week, pumpkin seeds, magnesium foods, omega-3, gut foods and protein at breakfast.",
                            "Settings → Health & Nutrition → Share with Apple Health saves each meal to Health and reads food logged by other apps, so totals are complete. Delete a meal in Keel and it's removed from Health too.",
                            "Meals also show up in your Daily log."]),
        GuideSection(icon: "folder.badge.gearshape", color: .indigo, title: "Smart notes organizing",
                     summary: "Loose notes find their folder.",
                     tips: ["Reorganize everything (the stack icon at the top of Notes): Keel reads your pages and builds workspaces for the big areas of your life, like Work, Personal and Faith, with a folder for each subject inside, then places every page. Review it, rename anything, untick what should stay, and Apply. Undo any time from the same screen.",
                            "Notes opens on your folders, each with its page count and latest pages. Tap one to see what's inside. Pages without a folder wait in Unfiled. Hold a folder to rename or remove it (its pages are kept), and tap New folder to make one.",
                            "Notes → Organize (or hold ✎ → Organize my notes). Apple Intelligence reads each note without a folder on your iPhone and suggests where it goes, including new folders when nothing fits.",
                            "Review the list, untick anything or pick a different folder, then tap Move. Nothing moves without you.",
                            "Turn on Auto-file new notes and Keel files new notes into your existing folders when it's sure, about 10 minutes after you stop editing. It never makes folders by itself, and a note you move back stays put."]),
        GuideSection(icon: "textformat.size", color: .gray, title: "Text size & Display Zoom",
                     summary: "Bigger text, same calm layout.",
                     tips: ["Keel follows your iPhone's text size, including Larger Text in Accessibility, and works with Display Zoom.",
                            "As text grows, card grids (Compass, Notes folders, reviews, nutrition) switch to fewer columns so nothing gets squeezed, and tab bars scroll instead of running off the screen.",
                            "Settings → Appearance → Text Size changes Keel's text without touching the rest of your iPhone."]),
        GuideSection(icon: "brain.head.profile.fill", color: .pink, title: "Brain map",
                     summary: "See how your notes connect, inside a brain.",
                     tips: ["Notes → the brain button (top left), or the Brain map tile. Every page is a neuron; links between pages are connections, with signals travelling along them.",
                            "Your biggest folders each get a lobe (frontal, parietal, temporal, occipital), and databases live in the cerebellum, which handles routine. Tap a lobe chip to light it up.",
                            "Tap a neuron to see everything it connects to, jump between linked pages, or open it. Pinch to zoom, drag to look around, or search to find a note.",
                            "Link pages with @ or [[Page name]] to grow connections. Sub-pages show as dotted links (turn them off in the map's options)."]),
        GuideSection(icon: "bookmark.fill", color: .blue, title: "Save Points",
                     summary: "Picks up where your brain left off.",
                     tips: ["If you leave Keel in the middle of a reply, a page or a task, it remembers exactly where you were: the draft, the last line you wrote and the next step.",
                            "Come back after a few minutes and a card offers to resume. One tap reopens the draft, the page or the task.",
                            "Leave for a meeting and, right after it ends, a notification (and a watch tap) says what you were doing.",
                            "See your recent save points in Today → ⊞ → Save points. Locked notes are never saved, and you can turn it off there."]),
        GuideSection(icon: "tortoise.fill", color: .orange, title: "Dread Radar",
                     summary: "Finds what you're avoiding, and proves it's usually not that bad.",
                     tips: ["Keel notices emails you keep opening without replying, tasks that keep moving and focus sessions you stop early on the same task.",
                            "It guesses why (too big, unclear, money, a hard conversation, boring admin) and offers the fix that fits: shrink it, ask the one question, write your first sentence, or a 2-minute sprint.",
                            "Before you start, guess how bad it'll be. Afterwards, say how bad it was. Keel shows the gap, like “You expect a 4. It's usually a 2”, and reminds you of it next time.",
                            "Other ways in: a body double, asking for more time without guilt, or letting it go. Swipe Not avoiding to hide anything it got wrong."]),
        GuideSection(icon: "person.2.wave.2.fill", color: .indigo, title: "Focus Room (body doubling)",
                     summary: "Work alongside a calm companion when starting is the hardest part.",
                     tips: ["Open it from Focus (top left), Today's ⊞, or Body double on a task. Pick what you're working on, a companion and a sound.",
                            "Just 5 minutes: the easiest way to start. When it ends, keep going for 10 or 25 more, or stop with no guilt.",
                            "Gentle check-ins every 5, 10 or 15 minutes ask if you're still on track. With the phone locked they arrive as a notification and a tap on Apple Watch.",
                            "Tap I drifted any time: Keel gives you one tiny step to restart with."]),
        GuideSection(icon: "list.number", color: .orange, title: "Routines with timers",
                     summary: "Morning, evening and out-the-door, one step at a time.",
                     tips: ["Today → ⊞ → Routines. Start one and each step gets its own timer, with a bar for the whole routine. The screen stays on while you follow along.",
                            "Set a “done by” time and Keel warns you if you're running late, and offers to skip steps you marked as skippable.",
                            "If you leave Keel, a notification tells you when a step is up. Routines also run on Apple Watch with a tap when each step ends.",
                            "Three starters are included; edit them or make your own.",
                            "Hold a routine on Today or in Tasks to start it, tick it all, edit it or delete it."]),
        GuideSection(icon: "mappin.and.ellipse", color: .green, title: "Location reminders",
                     summary: "Remind me when I get to the store, or leave work.",
                     tips: ["On a task, choose Location, then a saved place or any address, and whether to remind you when you arrive or leave. It works even when Keel is closed.",
                            "Save Home, Work, Gym and Store once in Settings → Tasks → Places, then pick them in one tap.",
                            "Leaving-home checklist: as you leave Home, Keel reminds you of keys, wallet, phone, meds… Edit the list in Places.",
                            "Tasks synced to Apple Reminders use its location alert instead, so you never get two."]),
        GuideSection(icon: "video.badge.checkmark", color: .orange, title: "Meeting autopilot",
                     summary: "Never miss the start of a call.",
                     tips: ["As each meeting starts, Keel nudges you with Join and Record notes buttons. Join opens Zoom, Google Meet, Teams, Webex, FaceTime and more; Record starts AI meeting notes right away.",
                            "A Lock Screen and Dynamic Island timer shows how long is left in the meeting, with one-tap Join. A red dot means Keel is recording notes.",
                            "Today's Up next shows Join and Record 15 minutes before a meeting. The Next Event widget becomes a Join button when a call is about to start.",
                            "On Apple Watch, the calendar shows which events are video calls and how long is left in the current one.",
                            "Only real meetings get nudges: events with other people or a call link. Change the timing or turn it off in Settings → Calendars → Meetings."]),
        GuideSection(icon: "waveform.badge.mic", color: .red, title: "AI meeting notes",
                     summary: "It knows the context and fills in the detail.",
                     tips: ["Type /meeting in any page (or Notes → ✏️ → Record a meeting). Transcription happens on your iPhone; pause and resume any time.",
                            "Before writing, Keel reads the context: the calendar invite and agenda, your last meeting with the same name and its open action items, recent emails and promises with the attendees, and what it knows about you.",
                            "It also looks things up on the web: the websites of the companies attendees work at, links in the invite, and Wikipedia for topics and acronyms that come up. With your own Claude, ChatGPT or Gemini key, that AI runs a live web search too. Names are never sent; turn it off in Settings → AI & Privacy.",
                            "Jot quick notes in the My notes tab while you listen. Afterwards each one is expanded with names, numbers and reasons from the conversation.",
                            "Pick the meeting type under the title (General, 1:1, Standup, Sales or client call, Interview, Brainstorm, Class) and the notes focus on what matters for it.",
                            "Tap End when the meeting's over. Keel checks the transcript against the recording, fills any gaps, and writes the notes automatically: a header with date, length and attendees, Summary, Action items, Key discussion points, Decisions, Open questions, Your notes, and the full timestamped transcript in a toggle.",
                            "With Claude connected (Settings → AI & Privacy), the whole meeting is read in one pass for sharper notes; otherwise Apple Intelligence reads it in parts on your iPhone.",
                            "Meetings in other languages: tap the meeting type under the title and set Translate to. You see each line translated as people talk, and the notes, tasks and a translated transcript come out in your language, with the original kept. Set Spoken language if it isn't your own.",
                            "In a saved meeting, Translate turns the transcript into any of 20 languages, or makes a translated copy of the notes to share. Touch and hold Email recap to send it in the other person's language.",
                            "Ask about this meeting: after the notes are written, ask things like “What did Sam say about the budget?” and get an answer from the transcript.",
                            "Recording keeps going if you switch screens or lock your iPhone, and picks up again after a call.",
                            "Your action items become tasks; other people's become “follow up with…” waiting tasks. Email recap sends everyone the summary and next steps."]),
        GuideSection(icon: "books.vertical.fill", color: .brown, title: "Read later",
                     summary: "Save articles for when you have the energy.",
                     tips: ["In Safari, tap Share → Keel. Or paste a link in Read later.",
                            "Each link gets a short on-device summary, so you can decide what's worth your time.",
                            "Articles open in a clean reader view."]),
        GuideSection(icon: "point.3.filled.connected.trianglepath.dotted", color: .indigo, title: "Odyssey plan",
                     summary: "Imagine three different five-year futures.",
                     tips: ["Life as planned, Plan B, and a Wild card where money and opinions don't matter.",
                            "Rate each for resources, how much you like it, confidence and fit.",
                            "Compare them side by side, then try one small experiment."]),
        GuideSection(icon: "calendar.badge.clock", color: .orange, title: "Auto-schedule & focus rounds",
                     summary: "Let Keel find time for your tasks, then work in rounds.",
                     tips: ["Tap Auto-schedule (Today or Tasks) to fit today's tasks into the gaps in your calendar.",
                            "Turn on Focus rounds for short breaks between rounds and a longer one every fourth.",
                            "Add Keel Capture and Keel Focus to Control Center or the Action button."]),
        GuideSection(icon: "person.crop.circle.badge.questionmark", color: .blue, title: "Screener & keep in touch",
                     summary: "Protect your inbox, and protect your relationships.",
                     tips: ["New senders wait in Inbox → Screener until you let them in or block them.",
                            "Add the people who matter in Keep in touch (⊞ menu). Keel nudges you when it's been too long.",
                            "Call, text or email them in one tap from the reminder."]),
        GuideSection(icon: "face.smiling", color: .pink, title: "Daily check-in",
                     summary: "Ten seconds on how you feel, and one good thing.",
                     tips: ["Tap a face on Today and pick your energy. With Health connected, last night's sleep is saved too.",
                            "Today → ⊞ → Mood journal: mood, energy and sleep over time, every highlight, and patterns like “better mood after 7+ hours of sleep”.",
                            "One-minute journal: after checking in, tap 1-min journal for a daily question and one good thing. Talk instead of typing with the keyboard mic.",
                            "Patterns compares your mood with sleep, meetings, meds, focus time and tasks finished, once there are at least 3 days on each side.",
                            "Want a nightly nudge? Settings → Notifications → One-Minute Journal."]),
        GuideSection(icon: "list.bullet.rectangle", color: .mint, title: "Daily log & breathing",
                     summary: "Everything you did today, next to your journal.",
                     tips: ["Every breathing session goes into today's log, whether it was on iPhone (Today → ⊞ → Breathe, or I'm overwhelmed) or Apple Watch.",
                            "The log also shows tasks finished, focus sessions, meds taken, habits, routines, meetings, your check-in and things you faced with Dread Radar, in time order.",
                            "Meditate (Today → ⊞ → Calm toolkit) has guided sessions for settling, focusing and falling asleep, read aloud on your device. Breathe has four patterns to pick from.",
                            "Open it from the check-in card on Today (Day log), Today → ⊞ → Daily log, or under any day in the Mood journal. Swipe through past days with the arrows.",
                            "Add your own line to today's log, like “walked to the park”."]),
        GuideSection(icon: "list.bullet.clipboard", color: .green, title: "Plan your day",
                     summary: "A 3-minute morning ritual that fits your day to your time.",
                     tips: ["Each morning Today offers Plan your day: decide what to do with yesterday's leftovers, tick today's tasks, then see them against the free time you really have.",
                            "If you've planned more than fits, Keel says so before the day does. Then time-block it all onto your calendar in one tap.",
                            "Calm mode (Today → ⊞ or Settings → Appearance) shows only your next thing and what's coming up, with no counts or red overdue dates."]),
        GuideSection(icon: "calendar.badge.clock", color: .red, title: "Scheduling from email",
                     summary: "Less back-and-forth when making plans.",
                     tips: ["Writing an email? The snippets menu has Insert my availability: your free times for the next five workdays.",
                            "Calendar → filter menu → Share my availability sends the same list anywhere.",
                            "In any email's ⋯ menu, Add to Calendar reads the plan, time and place and opens a ready-made event.",
                            "Conversations have Summarize: what it's about, what was decided and what's waiting on you. Long threads summarize themselves."]),
        GuideSection(icon: "photo.on.rectangle.angled", color: .purple, title: "Vision board, folders & people",
                     summary: "Inspiration and order.",
                     tips: ["Give any goal a picture; Goals → Vision board shows them all with your why.",
                            "Long-press a note → Move to Folder. Folders appear as chips at the top of Notes.",
                            "Keep in touch suggests people you email often, so the important ones don't drift."]),
        GuideSection(icon: "lifepreserver.fill", color: .mint, title: "When it's all too much",
                     summary: "Tools for overwhelm, boredom and switching gears.",
                     tips: ["Tap the lifebuoy on Today when you're overwhelmed: one minute of guided breathing, name what's going on, then Keel shrinks today to one tiny step and can move everything non-urgent to tomorrow.",
                            "Dopamine menu (Today → ⊞): your own list of healthy boosts (quick starters, fulfilling mains, sides for boring tasks, desserts with a timer). Tap Pick one for me.",
                            "Transition warnings nudge you a few minutes before each event so switching gears isn't a jolt (Settings → Calendars)."]),
        GuideSection(icon: "bubble.left.and.bubble.right.fill", color: .blue, title: "Conversations & bulk actions",
                     summary: "A tidier inbox and faster cleanup.",
                     tips: ["Inbox groups emails into conversations. Open one to read the whole thread; archiving it archives every message.",
                            "Inbox → ⋯ → Select Messages to archive, read, star or trash many at once. Tasks → wand → Select Tasks works the same way.",
                            "Choose what swiping does in Settings → Mail → Swipe Actions."]),
        GuideSection(icon: "text.book.closed.fill", color: .indigo, title: "Reading, translation & backup",
                     summary: "Easier reading, any language, and your data safe.",
                     tips: ["In an email's ⋯ menu, Reading mode shows bigger, spaced text and can bold the start of each word to help your eyes keep their place.",
                            "Translate any email on your iPhone, in any language Apple supports.",
                            "Ask Keel now knows your notes, trips, packages, subscriptions, weather, habits, focus time and mood: “When's my flight?”, “What did I write about the budget?”",
                            "Weekly review starts with a short, kind note about your week, written on your iPhone.",
                            "Settings → Data & Storage → Back Up Now saves everything to Files or iCloud Drive. Restore picks a backup and finishes the next time you open Keel.",
                            "Siri: “Brain dump in Keel” to say everything on your mind, and “Plan my day in Keel”."]),
        GuideSection(icon: "calendar.day.timeline.left", color: .teal, title: "Plan the week & statistics",
                     summary: "See the whole week and how you're really doing.",
                     tips: ["Tasks → wand → Plan the week: drag tasks onto days and watch each day's load against its free time.",
                            "Smart lists: tap + Smart list in Tasks to save a filter like “High priority, due this week, #work”.",
                            "Tasks → wand → Statistics: tasks done per day, your streak, your most productive hour and how your estimates compare.",
                            "Tasks → wand → Manage tags: rename, merge or remove tags everywhere.",
                            "In a note's ⋯ menu, Save as Template. New notes can start from it; {{date}} fills in today's date.",
                            "Lock Screen widgets: your next medication dose and today's momentum."]),
        GuideSection(icon: "lock.square.stack", color: .orange, title: "Task power tools",
                     summary: "Dependencies, attachments and smarter repeats.",
                     tips: ["Blocked By: a task waits for another to finish. It won't be suggested or scheduled until then, and Keel tells you when it's unblocked.",
                            "Attach photos and files to any task: receipts, forms, screenshots.",
                            "Custom repeat → Count From When I Finish: “every 2 weeks” starts from the day you actually did it.",
                            "Calendar → filter menu: World clock with a time converter, Shared calendars and Event templates. Use templates from + → From template."]),
        GuideSection(icon: "airplane", color: .blue, title: "Trips & catch up",
                     summary: "Travel plans and a clear inbox, sorted for you.",
                     tips: ["Flight, hotel, car, train and restaurant confirmations in your email become Trips (Inbox → ⋯ → Trips). Add any booking to Calendar in one tap; flights get a 3-hour alert.",
                            "Today shows your next booking with its confirmation code.",
                            "Inbox → Catch me up: Apple Intelligence explains your unread mail by who needs what, and clears the noise in one tap.",
                            "Inbox → ⋯ → Attachments: every file you've been sent, searchable by name.",
                            "Each mail account can have its own signature (Settings → Mail Accounts)."]),
        GuideSection(icon: "shippingbox.fill", color: .brown, title: "Found in your email",
                     summary: "Subscriptions, bills and packages, without lifting a finger.",
                     tips: ["Today → ⊞ → Bills & money: everything you pay for, found in receipts, bills and trial emails, with a monthly total and what's going out in the next 30 days. Keel reminds you 2 days before a renewal or bill.",
                            "Free trials: Keel spots “your trial ends…” emails and warns you before they turn into a charge. Swipe one for How to Cancel.",
                            "Price rises are flagged in red with the old price, and you get a heads-up when one happens.",
                            "Bills become “Pay …” tasks on their due date automatically (turn off at the bottom of Bills & money).",
                            "Today → ⊞ → Deliveries: packages from shipping emails, with one-tap tracking. Today shows what's arriving.",
                            "Long-press an email → Pin to Top to keep it above everything in Inbox.",
                            "In any task, tap Start to time it. Keel adds the minutes to the task and your Time audit."]),
        GuideSection(icon: "lock.fill", color: .gray, title: "Privacy lock",
                     summary: "Keep Keel and private notes behind Face ID.",
                     tips: ["Settings → AI & Privacy → Require Face ID. Keel locks when you leave and blurs itself in the app switcher.",
                            "Lock a single note from its ⋯ menu. Locked notes are hidden from search, iPhone search and AI.",
                            "Export any note as Markdown or PDF from the same menu."]),
        GuideSection(icon: "sun.horizon.fill", color: .orange, title: "Morning briefing & meeting prep",
                     summary: "Know the shape of your day before it starts.",
                     tips: ["Every morning a notification sums up your first event, top tasks, meds, important email and weather. Set the time in Settings → Notifications.",
                            "Meetings with attendees show Prep on Today: recent emails with those people, promises you made them, related tasks and notes, and a one-tap AI brief.",
                            "Keel also nudges you 10 minutes before a meeting that has something to prep."]),
        GuideSection(icon: "square.grid.2x2.fill", color: .blue, title: "Interactive widgets",
                     summary: "Get things done from your Home Screen.",
                     tips: ["Add the Today's Tasks widget and tap a circle to complete a task without opening Keel.",
                            "The Habits widget lets you tick off today's habits with one tap."]),
        GuideSection(icon: "pills.fill", color: .mint, title: "Medications",
                     summary: "Never wonder “did I already take it?” again.",
                     tips: ["Today → ⊞ → Medications: add each med, its dose and times. Reminders have a Taken button right on the notification.",
                            "Forgot to tap it? Keel nudges you once more 30 minutes later.",
                            "Ask Siri “Did I take my meds in Keel?” or log a dose from Apple Watch.",
                            "Turn on Count pills to get a refill reminder before you run out."]),
        GuideSection(icon: "trophy.fill", color: .orange, title: "Momentum & achievements",
                     summary: "A kind score that celebrates progress.",
                     tips: ["Today → ⊞ → Achievements: your daily momentum from tasks, focus, habits and your check-in. It only goes up.",
                            "Unlock achievements for focus hours, habit streaks, inbox zero days and more."]),
        GuideSection(icon: "car.fill", color: .red, title: "Time to leave & pinned tasks",
                     summary: "Get out the door on time, keep key tasks in sight.",
                     tips: ["For events with an address, Keel checks Apple Maps travel time and alerts you when to leave. Up next on Today shows “Leave by”. Change car, transit or walking in Settings → Calendars.",
                            "Long-press a task → Pin to keep it at the top of Tasks and Today. Duplicate copies it with all its details.",
                            "Full-screen alarms: turn on in Settings → Tasks, or per task under its alert. The task takes over the screen like an alarm clock, with Done and Snooze.",
                            "Events that appear in two calendars (like an invite in Google and iCloud) show only once."]),
        GuideSection(icon: "cloud.sun.fill", color: .cyan, title: "Weather & focus history",
                     summary: "Plan around the sky and see when you focus best.",
                     tips: ["Today shows the weather under the greeting, and Plan my day puts outdoor tasks in the dry, warmer hours. Data from Apple Weather.",
                            "Today → ⊞ → Focus history: 30 days of focus time, your average session, best day and best hour."]),
        GuideSection(icon: "bubble.left.and.bubble.right.fill", color: .teal, title: "Teams and sharing",
                     summary: "Channels, direct messages and shared work with the people you choose. Everything else stays yours.",
                     tips: ["Teams (its own tab, and in Compass): your teams are down the side. Each has channels, projects, notes, tasks, lists, a calendar, files and training.",
                            "In a channel, type @ to mention someone. Press and hold a message to react, reply in a thread, edit or delete it. A task or note in the chat is the real one, so ticking it ticks it for everyone.",
                            "The gear shows who's here, who can invite and add channels, and which alerts you get. Guests only see the channels you pick.",
                            "Share is on notes, tasks, lists, events, routines, meals and workouts. Pick people or teams and choose Can edit or Can view. Open it again to stop sharing.",
                            "Today, Tasks and Calendar have chips: Everything, Mine, or one team. Turn team work off on any of them in Teams → the person icon."],
                     chapter: .yours),
        GuideSection(icon: "dumbbell.fill", color: .pink, title: "Train",
                     summary: "Today's workout, one exercise at a time, or the whole table.",
                     tips: ["Start today's workout, an empty one, or one of your routines. Weights and reps are filled in from last time.",
                            "During a workout, switch between one exercise at a time and the table of every set. Keel remembers which you like.",
                            "When you finish, see your new bests, save it as a routine, or share it."],
                     chapter: .body),
        GuideSection(icon: "person.3.fill", color: .green, title: "Shared calendars & habit library",
                     summary: "Coordinate with family and start habits in one tap.",
                     tips: ["Today → ⊞ → Shared calendars: pick family or shared calendars, see each one's day, and find when everyone's free.",
                            "Habits → library icon: ready-made stacks like Morning launch, Shutdown ritual and Wind down."]),
        GuideSection(icon: "applewatch", color: .gray, title: "Apple Watch",
                     summary: "Keel on your wrist.",
                     tips: ["Your one thing, energy and a mood check-in right on the home screen.",
                            "Today's tasks (swipe for tomorrow), calendar, important email (swipe to archive) and habits.",
                            "Ask Keel by voice; your iPhone answers with Apple Intelligence.",
                            "Focus timer, Keep in touch with one-tap call or text, promises, follow-ups, countdowns and Day in review.",
                            "Weather on the home screen, a 7-day focus chart, and your mood week.",
                            "Log medication with a tap and check today's momentum score.",
                            "Your morning briefing appears on the home screen until 11 AM.",
                            "Your next trip shows on the home screen, and Inbox shows how many emails are unread.",
                            "Momentum shows tasks done this week and your streak.",
                            "Ask Keel has one-tap questions: meds, packages, trips and your week.",
                            "Capture → New event: “Lunch with Sam Friday 1pm” goes straight onto your calendar.",
                            "Autopilot: approve or dismiss what Keel prepared, right from your wrist.",
                            "Breathe: one minute of box breathing with taps on your wrist. Need a boost? picks from your dopamine menu.",
                            "World clock for your saved cities. Calm mode on your iPhone simplifies the watch home screen too.",
                            "Capture → Brain dump: ramble into your watch and your iPhone sorts it. Deliveries and your subscriptions total are on the home screen.",
                            "Complications: one thing, next event, tasks left and countdown."]),
        GuideSection(icon: "app.connected.to.app.below.fill", color: .indigo, title: "Connected apps",
                     summary: "Bring in what matters from the rest of your iPhone.",
                     tips: ["Settings → Connected Apps shows every connection and sets them up in one tap.",
                            "Share any note, message, photo or link → Keel. Links go to Read later, everything else to Notes.",
                            "Tasks from screenshots: Keel reads recent screenshots on your iPhone and suggests tasks.",
                            "Health: last night's sleep suggests today's energy. Contacts: birthdays become countdowns.",
                            "Shortcuts can import Apple Notes or turn incoming messages into tasks, with your permission."]),
        GuideSection(icon: "folder.fill", color: .blue, title: "Projects & sorting",
                     summary: "Big outcomes, broken down; loose ends, sorted.",
                     tips: ["Projects (Tasks toolbar or ⊞ menu): milestones, a deadline, progress and a board view.",
                            "Sort (tray icon in Tasks): decide on loose tasks one at a time: do now, today, a date, waiting, someday or delete.",
                            "During focus, park distracting thoughts in one tap; sort them afterwards.",
                            "Someday keeps nice-to-have ideas out of today's lists."]),
        GuideSection(icon: "link", color: .yellow, title: "Linked & daily notes",
                     summary: "Connect your thinking.",
                     tips: ["Type [[Note name]] to link notes; each note shows its links and what links to it.",
                            "Notes → ✎ → Today's note opens a daily page with today's events."]),
        GuideSection(icon: "text.badge.plus", color: .blue, title: "Snippets & digest",
                     summary: "Faster email, calmer inbox.",
                     tips: ["Insert saved replies while writing (the ⊕ text button), and edit them in Settings → Mail → Snippets.",
                            "Inbox → 📰 Digest: today's newsletters summarized together, then archive them all."]),
        GuideSection(icon: "paintpalette.fill", color: .pink, title: "Make it yours",
                     summary: "Choose your app icon and accent color.",
                     tips: ["Settings → Appearance: five app icons and six accent colors."]),
        GuideSection(icon: "hourglass", color: .teal, title: "Countdowns, boards & undo",
                     summary: "Little things that make a big difference.",
                     tips: ["Countdowns (⊞ menu) for trips and launches, plus a Home Screen widget.",
                            "Tasks → wand menu → Show as board: drag cards between To do, Doing and Done.",
                            "Deleted a task or archived an email by mistake? Tap Undo.",
                            "Notes take photos, sketches and scanned documents, and scanned text is searchable.",
                            "Focus sounds: brown, pink or white noise, weather, slow music that never loops, and Boost with a pulse you can set. All made on your iPhone.",
                            "Monthly review (⊞ menu): the month at a glance, mood, goals and a short reflection."]),
        GuideSection(icon: "magnifyingglass", color: .gray, title: "Search, templates & places",
                     summary: "Find anything, reuse checklists, and get reminded in the right place.",
                     tips: ["Tap 🔍 on Today to search tasks, notes, email, events, links, goals and people. Keel tasks and notes also appear in iPhone search.",
                            "Search understands plain English: “emails from sam last week”, “overdue tasks”, “unread with attachments”. Press Search to let Apple Intelligence read trickier requests.",
                            "Tasks → wand menu → Templates: reusable checklists like a packing list or weekly reset.",
                            "In a task, tap Location to be reminded when you arrive at or leave a place.",
                            "Calendar → + → Quick event: “Lunch with Sam Thu 1pm for 90 min”.",
                            "In the evening, Today shows Day in review: see what you did and set up tomorrow."]),
        GuideSection(icon: "slider.horizontal.3", color: .orange, title: "One Today, made yours",
                     summary: "Today is one screen you shape: the top part, then any cards you pick, in your order.",
                     tips: ["Today → ⋯ → Edit Today (or the Edit Today button at the bottom). Add any card: Body, meds, email that needs you, the Voyage, energy, promises, countdowns, awaiting reply, keep in touch and more.",
                            "Drag cards to reorder; swipe to remove. Under Top of Today, hide the date line, wave chart, events line, plan button or done tasks, choose how many waypoints show, rename the heading, or put the cards above it.",
                            "The ⊞ button (top bar, and next to Edit Today) opens Compass, every tool in Keel.",
                            "The Focus bar above the tabs starts focus in one tap and shows the timer while it runs. Switch it on or off in Edit Today (it's set per device)."],
                     chapter: .day),
        GuideSection(icon: "textformat", color: .yellow, title: "Formatting a page",
                     summary: "Bold, italic, underline and much more, from the bar above the keyboard.",
                     tips: ["Tap in a line: B, I and U format your selection, or the whole line if nothing is selected. Tap again to take it off.",
                            "Aa has the rest: strikethrough, code, link, highlight and text colours, turn the line into a heading, list, to-do, quote, callout or code, indent, paste with formatting and clear formatting.",
                            "Hold any line for Turn into, colour and background, comments, links and Make it a task.",
                            "More (⋯) → Page style changes the whole page: font (default, serif, mono, rounded), text size and a background colour."],
                     chapter: .notes),
        GuideSection(icon: "heart.text.square", color: .pink, title: "Body, your way",
                     summary: "Log in one tap and keep only the Body cards you care about.",
                     tips: ["The quick-log row at the top of Body → Today: water, coffee, meds, a symptom, as-needed medicine, blood pressure or a sore spot.",
                            "Edit page, at the bottom of Body, moves, adds and removes anything on it: about 50 cards, any single number, and a shortcut to any tool. The gear at the top has the rest.",
                            "Equipment and gyms: tick what you have or pick your gym, and workouts use only what's there."],
                     chapter: .body),
        GuideSection(icon: "steeringwheel", color: .teal, title: "The Captain",
                     summary: "Keel Intelligence has a name and a personality: the Captain, your first mate for the day.",
                     tips: ["Ask the Captain (Compass → Ask & coach, or Today's menu): check your day, add or finish tasks, make events, find email, start focus.",
                            "The Captain picks one clear next step when your head is full, never shames you for what slipped, and celebrates real wins.",
                            "Choose how it talks in Settings → The Captain: steady and warm, straight to the point, or upbeat.",
                            "Your writing (dictation, replies in your voice) always sounds like you, not the Captain."],
                     chapter: .ai),
        GuideSection(icon: "flask.fill", color: .pink, title: "Body Experiments",
                     summary: "Fair tests on your own body: find out what really changes your sleep and recovery.",
                     tips: ["Body → Today → Experiments → New experiment. Pick an idea (caffeine after 2 PM, late dinners, alcohol, screens in bed, magnesium…) or ask your own.",
                            "Keel splits the next 2–4 weeks into “do it” and “skip it” days at random, tells you each morning which it is, and asks if you stuck to it.",
                            "It reads the result from Apple Health the next morning, then tells you if the difference is likely real, how big it is, and how sure it is."],
                     chapter: .body),
        GuideSection(icon: "doc.on.doc", color: .yellow, title: "Page templates",
                     summary: "Start a page from a ready-made template: meetings, content creation, planning and personal.",
                     tips: ["Notes → + → From template: meeting agenda, 1:1, meeting notes, retrospective, project kickoff; content brief, content calendar, social post, video script, podcast episode, blog post, newsletter; weekly plan, project plan, goals, decision, event plan; journal, gratitude, book notes, talk outline, trip plan.",
                            "Make your own: on any page, ⋯ → Save as template. Yours appear under Your templates."],
                     chapter: .notes),
        GuideSection(icon: "lock.app.dashed", color: .teal, title: "Blocking apps while you focus",
                     summary: "Shield and Locked focus block the apps you choose with Screen Time.",
                     tips: ["Start focus → pick Shield or Locked → Choose apps to block, and allow Screen Time once.",
                            "The apps stay blocked until the session ends, even if Keel closes. Soft focus only hides your inbox and holds Keel's alerts."],
                     chapter: .routines),
        GuideSection(icon: "sailboat.fill", color: .teal, title: "Your day as a voyage",
                     summary: "The Voyage card on Today lays your routines out in the order you'll live them, and you tick steps off right there.",
                     tips: ["Each routine is a stop on the day. Tap a step's circle to tick it off; no need to open the routine.",
                            "Long routines stay short: steps are grouped, so you see what's next instead of every step. Open the group to see the rest.",
                            "Not doing a step today? Take it out for today only; it's back tomorrow. To change a routine for good, edit it (Routines → the routine → Edit) and remove or reorder steps.",
                            "It starts fresh every morning, and a finished routine is written to your daily log."],
                     chapter: .routines),
        GuideSection(icon: "checklist", color: .teal, title: "Routines from your Reminders lists",
                     summary: "A Reminders list you already keep (\"Morning\", \"Bedtime\", \"Sunday reset\") can be a routine.",
                     tips: ["Routines → Use a Reminders list as a routine… and pick the list. Its open items become the steps.",
                            "Ticking a step on the Voyage completes that reminder, so Reminders stays in step. A repeating reminder rolls to its next date and stays in the routine.",
                            "Add something to the list in Reminders and it appears in the routine the next time Keel looks.",
                            "Suggested for you (top of Routines): lists that look like routines, with why Keel thinks so. Nothing is linked until you say yes."],
                     chapter: .routines),
        GuideSection(icon: "arrow.down.right.and.arrow.up.left", color: .teal, title: "Tasks that fit a routine",
                     summary: "Loose tasks that really belong in a routine (\"Take vitamins\" in Morning) are found for you. You approve each one.",
                     tips: ["Keel matches by meaning, the time of day a task is due, and whether it repeats. Each suggestion says why.",
                            "When you link a routine, Keel offers the tasks that fit. Untick any you don't want, then Add.",
                            "Add by hand any time: open the routine → Add tasks… shows the suggestions first and every other task below.",
                            "In a routine linked to a Reminders list, the task moves into that list. In any other routine it becomes a step and the loose task is cleared. Undo puts it back."],
                     chapter: .routines),
        GuideSection(icon: "waveform", color: .purple, title: "Keel Voice: talk, and it writes like you",
                     summary: "Tap the mic in any Keel text box, talk naturally, tap again. You get clean, punctuated writing, not a transcript.",
                     tips: ["It removes \"um\" and repeats, keeps only your correction (\"Friday, no, Thursday\" → Thursday), adds punctuation, paragraphs and lists, and fits the tone to where you're writing (an email reads like an email).",
                            "Your words appear instantly, then tidy themselves a moment later. \"Use what I said\" always puts back your exact words.",
                            "Listening happens on this iPhone. The tidying is done by Apple Intelligence; only if it can't and you've connected Claude does Claude help.",
                            "Turn tidying off, or pick a language, in Settings → Keel Voice."],
                     chapter: .voice),
        GuideSection(icon: "text.book.closed.fill", color: .purple, title: "It knows your words",
                     summary: "Names, places and the language of your work come out spelled right.",
                     tips: ["Keel already knows the people, projects, lists and senders in your Keel, and words it finds in your notes and tasks.",
                            "Settings → Keel Voice → Your work: say what you do (\"pastor and men's coach\", \"ICU nurse\") and Keel adds the terms of your field.",
                            "Your words: add anything it keeps getting wrong. Your Snippets work too: say \"insert my address\" and it writes it out.",
                            "It learns from your fixes: when you correct a dictated word, Keel remembers and gets it right next time. See or remove them under Learned from your fixes."],
                     chapter: .voice),
        GuideSection(icon: "pencil.line", color: .purple, title: "Edit by voice: \"Keel, …\"",
                     summary: "Start with \"Keel\" to change what you've written instead of adding to it.",
                     tips: ["\"Keel, make this shorter.\" \"Keel, make it friendlier.\" \"Keel, turn this into a list.\" \"Keel, translate this into Spanish.\"",
                            "It works on the paragraph you're in (in the keyboard, the text before the cursor). With nothing written yet, \"Keel, write a thank-you to Sam for the meeting\" writes it for you."],
                     chapter: .voice),
        GuideSection(icon: "keyboard", color: .purple, title: "The Keel keyboard in every app",
                     summary: "Keel Voice in Messages, Mail, Notes, Slack or anywhere you type, on a keyboard that works just like Apple's.",
                     tips: ["Set it up once: Settings → General → Keyboard → Keyboards → Add New Keyboard → Keel. Tap Keel and turn on Allow Full Access (that's how the keyboard talks to Keel; nothing you type is collected).",
                            "In any app, hold or tap 🌐 to switch to Keel. The bar on top has suggestions and the mic.",
                            "It types like Apple's: the same keys and sizes, suggestions as you type, autocorrect (press Delete straight after to undo it), a period when you tap space twice, hold a letter for accents, and hold the space bar to move the cursor.",
                            "Tap the mic, talk, tap it again: your words go in tidied, already fitted to the app (an email in Mail, a casual text in Messages)."],
                     chapter: .voice),
        GuideSection(icon: "scribble", color: .purple, title: "Slide to type",
                     summary: "Draw a word by sliding across its letters without lifting your finger.",
                     tips: ["Slide from the first letter through each letter to the last, then lift. A soft trail follows your finger.",
                            "Keel picks the most likely word and puts a space before the next one for you. If it guessed wrong, tap one of the other words in the bar to swap it.",
                            "Tapping and sliding mix freely: tap short words, slide long ones."],
                     chapter: .voice),
        GuideSection(icon: "face.smiling", color: .purple, title: "Emoji and the rest of Apple's keyboard",
                     summary: "Everything you'd use on Apple's keyboard is on Keel's.",
                     tips: ["Tap 😀 for emoji: every emoji in Apple's groups, Frequently Used first, Search Emoji at the top, and hold one for skin tones.",
                            "Type a word like \"love\" or \"pizza\" and the matching emoji shows in the suggestions.",
                            "Your Text Replacements from iPhone Settings work (\"omw\" → \"On my way!\"), \"im\" becomes \"I'm\", quotes curl, and Delete right after a correction undoes it and teaches Keel the word.",
                            "Email fields get @ and . keys, web addresses get / and .com (hold it for .net, .org…), and number fields get Apple's number pad.",
                            "Hold punctuation and numbers for more: - for dashes, $ for other currencies, ? for ¿, 0 for °. Double-tap shift for caps lock."],
                     chapter: .voice),
        GuideSection(icon: "arrow.uturn.backward.circle", color: .purple, title: "Why the keyboard opens Keel (and how to make it rare)",
                     summary: "iOS never lets a keyboard use the microphone itself. Every dictation keyboard, Wispr Flow included, borrows its app's mic.",
                     tips: ["The first time you tap the keyboard's mic, Keel opens for a moment and turns the microphone on. Go back (swipe right along the bottom edge, or tap ‹ at the top left) and talk.",
                            "After that, every tap of the mic dictates right where you are, as long as Keel stays ready. iOS shows the orange dot while it is.",
                            "Make the trip rare: Settings → Keel Voice → Stay ready for → Until I end it. Then it only happens again if you end the session, restart your iPhone, or iOS closes Keel.",
                            "Make it almost never: turn on Get the keyboard ready when I open Keel. Just opening Keel arms the keyboard, so you never get sent there mid-message.",
                            "End it any time with End the session now (Settings → Keel Voice)."],
                     chapter: .voice),
        GuideSection(icon: "laptopcomputer.and.iphone", color: .gray, title: "Keel on Mac and iPad",
                     summary: "The same Keel, with the same tasks, notes, routines and settings, through your iCloud.",
                     tips: ["Install Keel on your Mac or iPad from TestFlight or the App Store and sign in with the same Apple Account.",
                            "On a Mac, Today is the Home board: large blocks for now, your day, tasks, mail, Body and water. Press Edit board to move, resize, color, add or remove them. The Logbook layout is in the ⋯ menu.",
                            "On iPad, and in the Logbook layout on Mac, the tabs are a sidebar, with a menu bar and keyboard shortcuts (⌘N new, ⌘F search everything, ⌘O open a page, ⇧⌘P plan my day).",
                            "Handoff: what you're reading on one device can be picked up on the other."],
                     chapter: .everywhere),
        GuideSection(icon: "lightbulb", color: .cyan, title: "AI & privacy",
                     summary: "Keel's AI runs on your iPhone with Apple Intelligence. It's free and private.",
                     tips: ["Prefer Claude, ChatGPT or Gemini? Add your own API key in Settings → AI & Privacy (billed by that provider).",
                            "Turn it on in iPhone Settings → Apple Intelligence & Siri.",
                            "Writing Tools (rewrite, proofread) work in every text box.",
                            "Siri: “Add a task in Keel”, “What should I do now in Keel”, “Brain dump in Keel”, “Did I take my meds in Keel”. Ask Keel can still tell you your promises and next meeting."]),
    ]
}

/// Settings → How Keel works: the whole app, chapter by chapter, searchable.
struct FeatureGuideView: View {
    @State private var search = ""

    private var hits: [GuideSection] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        let words = q.split(separator: " ").map(String.init)
        return Guide.sections.filter { s in
            let text = ([s.title, s.summary] + s.tips).joined(separator: " ").lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    var body: some View {
        List {
            if !search.isEmpty {
                if hits.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    ForEach(hits) { GuideSectionBlock(section: $0, showChapter: true) }
                }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        Text("Keel in one minute").font(DS.Font.title)
                        Text("Keel puts your email, calendar, tasks, notes, routines and health in one calm place, and does the sorting for you. Today tells you what matters now. The Log button takes anything in one line. Compass holds every other tool. Keel Voice lets you talk instead of type, in Keel and in every app. Most of it runs on this iPhone, and nothing changes in your mail, calendar or Reminders without you.")
                            .font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft)
                    }
                    .padding(.vertical, DS.Space.xs)
                }
                Section("Chapters") {
                    ForEach(GuideChapter.allCases) { c in
                        let count = Guide.sections.filter { $0.place == c }.count
                        NavigationLink { LazyView(GuideChapterView(chapter: c)) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: c.icon).font(.callout.weight(.semibold)).foregroundStyle(.white)
                                    .frame(width: 30, height: 30).background(c.color.gradient, in: .rect(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.title).font(DS.Font.body)
                                    Text(c.blurb).font(.caption).foregroundStyle(DS.Palette.inkSoft).lineLimit(2)
                                }
                                Spacer(minLength: 4)
                                Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(DS.Palette.inkSoft)
                            }
                            .padding(.vertical, 2)
                        }
                        .accessibilityIdentifier("guide.\(c.rawValue)")
                    }
                }
                Section {
                    NavigationLink { LazyView(HelpCenterView()) } label: { Label("Step-by-step: How do I…", systemImage: "questionmark.bubble") }
                    NavigationLink { LazyView(AssistantView()) } label: { Label("Ask Keel anything", systemImage: "bubble.left.and.text.bubble.right") }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $search, prompt: "Search the guide")
        .navigationTitle("How Keel works")
    }
}

/// One chapter of the guide, every section in full.
struct GuideChapterView: View {
    let chapter: GuideChapter
    var body: some View {
        List {
            ForEach(Guide.sections.filter { $0.place == chapter }) { GuideSectionBlock(section: $0) }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(chapter.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct GuideSectionBlock: View {
    let section: GuideSection
    var showChapter = false
    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Label { Text(section.title).font(DS.Font.title) } icon: {
                    Image(systemName: section.icon).foregroundStyle(section.color)
                }
                if showChapter { Text(section.place.title).font(.caption2).foregroundStyle(DS.Palette.inkSoft) }
                Text(section.summary).font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft)
            }
            .padding(.vertical, DS.Space.xs)
            ForEach(section.tips, id: \.self) { tip in
                Label { Text(tip).font(DS.Font.body).fixedSize(horizontal: false, vertical: true) } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(section.color.opacity(0.8))
                }
            }
        }
    }
}

/// First-launch welcome tour.
struct WelcomeTour: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("onboarding.done") private var done = false
    @State private var page = 0

    private let pages: [GuideSection] = [
        GuideSection(icon: "sailboat.fill", color: DS.Palette.accent, title: "Welcome to Keel",
                     summary: "Your email, calendar, tasks, notes, health and habits in one calm place, built for brains with a lot going on.", tips: []),
    ] + Guide.sections.prefix(5)

    var body: some View {
        VStack(spacing: DS.Space.l) {
            TabView(selection: $page) {
                ForEach(Array(pages.enumerated()), id: \.offset) { i, p in
                    VStack(spacing: DS.Space.l) {
                        Spacer()
                        Image(systemName: p.icon)
                            .font(.system(size: 64, weight: .semibold))
                            .foregroundStyle(p.color.gradient)
                            .frame(width: 120, height: 120)
                            .glassEffect(.regular.tint(p.color.opacity(0.2)), in: .rect(cornerRadius: 32))
                        Text(p.title).font(DS.Font.hero).multilineTextAlignment(.center)
                        Text(p.summary).font(DS.Font.body).foregroundStyle(DS.Palette.inkSoft)
                            .multilineTextAlignment(.center).padding(.horizontal, DS.Space.l)
                        if let tip = p.tips.first {
                            Text(tip).font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                                .multilineTextAlignment(.center).padding(.horizontal, DS.Space.xl)
                        }
                        Spacer()
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            Button {
                if page < pages.count - 1 { withAnimation(DS.spring) { page += 1 } } else { finish() }
            } label: {
                Text(page < pages.count - 1 ? "Next" : "Get started")
                    .font(DS.Font.headline).frame(maxWidth: .infinity).padding(.vertical, DS.Space.m)
                    .background(DS.Palette.accent, in: Capsule()).foregroundStyle(.white)
            }
            .padding(.horizontal, DS.Space.l)
            Button("Skip") { finish() }.font(DS.Font.caption).foregroundStyle(DS.Palette.inkSoft)
                .padding(.bottom, DS.Space.m)
        }
        .background(DS.Palette.canvas)
    }

    private func finish() {
        done = true
        Haptics.success()
        dismiss()
    }
}

/// Settings row: shows whether alerts are on, and fixes it in one tap.
struct NotificationStatusRow: View {
    @State private var status: UNAuthorizationStatus = .notDetermined
    @Environment(\.scenePhase) private var phase

    var body: some View {
        HStack {
            Label("Notifications", systemImage: "bell.badge")
            Spacer()
            switch status {
            case .authorized, .provisional, .ephemeral:
                Text("On").foregroundStyle(DS.Palette.calm)
            case .denied:
                Button("Turn on") { openSettings() }
            default:
                Button("Allow") {
                    Task {
                        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                        await refresh()
                    }
                }
            }
        }
        .task { await refresh() }
        .onChange(of: phase) { if phase == .active { Task { await refresh() } } }
    }

    private func refresh() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
    }
}
