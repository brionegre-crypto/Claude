# Keel performance audit (December 2026)

Keel is a native SwiftUI + SwiftData app, not a web app. Web metrics such as LCP, CLS, TBT and FCP don't apply.
The native equivalents are main-thread hangs, frame drops while scrolling, and the time from a tap to the
screen responding. Keel measures the first of these itself: **Settings → Data & Storage → Slow moments**
records every main-thread stall of 120 ms or more.

## Evidence used (real measurements, not estimates)

1. **Slow moments, build 277.** Stalls of 0.3–3.9 s on Today, Inbox, Tasks and Notes, mostly during sync steps:
   Reminders 1.3–1.4 s, Task alerts up to 2.6 s, Mail sorting 1.6 s.
2. **iOS disk-write diagnostic, build 277.** 1,074 MB written in one session. The call stacks show every
   sample coming from a SwiftUI list re-running its SwiftData query, ending in SQLite writing to temporary
   files.

## Root causes, in order of impact

| # | Problem | Root cause |
|---|---------|------------|
| 1 | Freezes after every sync step, on every screen | The database had no indexes. Each sorted list (newest mail, notes by edit date, task by id) made SQLite read every row, including full mail bodies and note pages, and sort them in temp files. Every save re-ran this for every list on screen, which explains the 1 GB of writes. |
| 2 | "Reminders" and "Task alerts" freezes | The Reminders sync compared every reminder with every task on the main thread, each time anything changed in Reminders. |
| 3 | "Mail sorting" freeze | It fetched every unsorted email (thousands on a big sync) to sort 5. |
| 4 | 3–4 s freezes on Notes | Build your houses → Preview read every page's text on the main thread in one go. |
| 5 | Pauses while typing in a note | The links section held a live query of every page, so each autosave re-read the whole library. |
| 6 | Hitches after sync, and when leaving the app | Briefing, Follow-ups, Keep in touch, Screener and Autopilot each loaded the entire mailbox on the main thread. |
| 7 | Sluggish Focus setup screen | A one-second timer redrew the whole screen even when no timer was running. |
| 8 | Misleading diagnostics | One 4 s freeze was logged as 4, 3, 2 and 1 s. |

## Changes

| Change | Files |
|--------|-------|
| SQLite indexes on sort keys and ids, built in the background after launch. The data model, data and iCloud sync are untouched. The query plans were checked: every list query now reads an index instead of a temp sort. | `App/StoreIndexes.swift` (new), `App/KeelApp.swift` |
| Reminders matching runs in a background model worker (same pattern as the existing `MailStore`), and the main thread only talks to EventKit. The sync rules are unchanged. | `Services/Sync/TaskStore.swift` (new), `Services/Calendar/CalendarService.swift`, `Services/Sync/SyncEngine.swift` |
| Mail sorting fetches only the emails it sorts this round. | `Services/Sync/SyncEngine.swift` |
| The house preview works a frame at a time and shows a spinner. | `Features/Notes/NoteHouses.swift` |
| The note links section loads pages once, and its outgoing links follow typing about a second behind. | `Features/Notes/NoteLinks.swift` |
| After-sync jobs, and archiving everything from one sender, read only the mail they need. | `Services/Briefing.swift`, `Services/Mail/MailExtras.swift`, `Features/People/PeopleView.swift`, `Features/Inbox/ScreenerView.swift`, `Features/Autopilot/Autopilot.swift` |
| Focus screens redraw every second only while a timer runs. | `Features/Focus/FocusView.swift`, `Features/Focus/FocusRoomView.swift` |
| Slow moments logs each freeze once. | `App/LagWatch.swift` |

## Pull to refresh

Pull to refresh used to run all of about 25 whole-library upkeep jobs on the main thread while you watched. Those
jobs are briefing, autopilot, appointments, promises, the Claude snapshot, widgets, Spotlight and the rest. This
caused the run of Today freezes at 2:36–2:39 in build 277. A pull on iPhone or iPad now gets mail, Reminders and
task alerts straight away and marks the upkeep to run when you next leave Keel, which is when iOS gives an app
spare time. On a Mac, which never leaves, a pull still runs everything. If you stay in Keel for 6 hours, the
upkeep still runs (`Services/Sync/SyncEngine.swift`).

## Features added in this round

- **Tasks:** Delete permanently, alongside the existing move to Recently deleted. It asks for confirmation and
  also removes the tasks from Apple Reminders in one save, so sync can't bring them back.
- **Tasks:** Select All / Select None while selecting.
- **Tasks:** Tasks menu → Delete completed tasks…, which shows the count and asks for confirmation.
- **Notes:** Recently deleted → Empty.
- **Notes:** Notes menu → Organize → Select pages…. Pick many pages, filter by folder or title, then Select All,
  Move to a folder, Favorite, Move to Recently deleted, or Delete permanently (also removes their photos and scans).
  Pages inside deleted ones move up a level, as when deleting one page (`Features/Notes/NoteBulk.swift`, new).

## Before and after

- **Before:** the Slow moments list and the 1,074 MB disk-write diagnostic above (build 277).
- **After:** not measured yet. Commits e8439c7 and 11930c1 built and passed Xcode Cloud's iOS and macOS
  archive and iOS test runs. The latest commit (6c81411) hasn't been built yet. No "after" numbers exist until
  the new build has been used on the phone. To get them, clear Slow moments, use Keel for a few hours, and
  share the list.

## Opening Keel

- `SyncEngine.openingPass()` is the only sync that opening Keel starts: Reminders and every mail account at the same
  time, right after the first frame. Launch and coming back share it. It replaced a mail sync at about 1.7 s (at launch
  only), a Reminders sync at 0.6 s and a second one at about 11 s.
- Gmail downloads six emails at a time, and unpacks them off the main thread.
- Upkeep nobody sees (`quietUpkeep`) runs on leaving and in background refresh, not in the seconds after opening.
- Leave-time work stops if you come back before it's done; it used to carry on over the freshly opened screen.
- A Reminders or Calendar change that alters no task no longer re-reads tasks on the main thread.
- Slow moments shows how long the last openings took. No before-and-after numbers yet: they need a real phone.

## Remaining work, by impact

1. **One shared mail list: looked at and not done.** Of the roughly ten screens with their own mail list, only
   4–5 stay loaded: Inbox (newest 1,000), and on Today the top 60, Needs you (8 days), Waiting on you
   (8 days) and Avoided (60 days, up to 600). The rest live in sheets and pages that unload when closed. With
   the new indexes each reload is a short index read. Sharing one list would save little and adds a real crash
   risk (an email deleted elsewhere still on screen), so it isn't worth it unless Slow moments points at Inbox
   or Today again.
2. **About 25 upkeep jobs** still run on the main thread, but now only when you leave Keel, in background
   refresh, or after 6 hours in the app (every 30 minutes on Mac). They no longer run while you use Keel. Moving
   each one into a background worker is still worth doing on Mac.
3. **Other places that read the whole mailbox or every note** (search, Brain views, Siri, Assistant). They run
   on demand, not on every save. Bound or move them as Slow moments shows them.
4. **`PremiumSurface.drawingGroup()`** flattens each card offscreen. Measure scrolling with and without it before
   changing it.

## Keeping it fast as Keel grows

- Never put an unbounded `@Query` on `EmailMessage` or `Note` in a screen that stays alive. Use a limit, a
  date window, or load once into `@State`.
- Whole-library work goes in a `@ModelActor` worker (`MailStore`, `TaskStore`), with values in and one save out.
- Any new property used to sort or look things up gets added to the `StoreIndexes` column list.
- A view updated by a timer should redraw only while something on it is actually counting.
- Check Slow moments after every TestFlight build. Each line names its screen and sync step.
