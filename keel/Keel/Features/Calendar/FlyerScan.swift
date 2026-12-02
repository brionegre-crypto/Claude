import SwiftUI
import PhotosUI
import EventKit
import Vision
#if !targetEnvironment(macCatalyst)
import VisionKit
#endif

// MARK: - Scan a flyer into events (Cozi Max's AI import, on the iPhone)
//
// Point the camera at a school flyer, a church bulletin, a sports schedule or a wedding invitation (or pick a photo
// or screenshot). Keel reads the text on the iPhone, finds every event with its date and time, and adds the ones you
// keep to your calendar, and to your family space's calendar if you like.

struct FlyerEvent: Identifiable, Hashable {
    var id = UUID()
    var include = true
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var location: String
}

@MainActor
enum FlyerReader {
    static func read(_ images: [UIImage]) async -> (text: String, events: [FlyerEvent]) {
        var text = ""
        for img in images { text += await NoteMedia.recognizeText(img) + "\n\n" }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ("", []) }
        if let ai = await withAI(text), !ai.isEmpty { return (text, ai) }
        return (text, fallback(text))
    }

    /// Apple Intelligence (or Claude, if you turned it on) reads the flyer like a person would.
    static func withAI(_ text: String) async -> [FlyerEvent]? {
        let now = Date()
        let prompt = """
        Today is \(now.formatted(.dateTime.weekday(.wide).year().month().day())) (time zone \(TimeZone.current.identifier)).
        Below is text read from a photo of a flyer, bulletin, invitation or schedule. List every event in it as a JSON array.
        Each item: {"title": short event name, "start": "YYYY-MM-DDTHH:MM" local time, "end": "YYYY-MM-DDTHH:MM" or "", "allDay": true or false, "location": place or ""}.
        If a date has no year, use the next time that date comes (not in the past). If there is no time, set allDay true and use T00:00.
        Reply with only the JSON array, nothing else.

        Flyer text:
        \(text.prefix(6000))
        """
        guard let raw = await AIRouter.shared.write(prompt),
              let r = raw.range(of: #"\[[\s\S]*\]"#, options: .regularExpression),
              let arr = try? JSONSerialization.jsonObject(with: Data(raw[r].utf8)) as? [[String: Any]] else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current; f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return arr.compactMap { o in
            guard let title = (o["title"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty,
                  let s = (o["start"] as? String).flatMap({ f.date(from: String($0.prefix(16))) }) else { return nil }
            let allDay = (o["allDay"] as? Bool) ?? false
            let e = (o["end"] as? String).flatMap { f.date(from: String($0.prefix(16))) }
            let end = (e ?? s.addingTimeInterval(allDay ? 86_400 : 3600))
            return FlyerEvent(title: title, start: s, end: end > s ? end : s.addingTimeInterval(3600), allDay: allDay, location: (o["location"] as? String) ?? "")
        }
    }

    /// Without AI: every date the iPhone can find, titled by the words on the same line (or the flyer's headline).
    static func fallback(_ text: String) -> [FlyerEvent] {
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return [] }
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let headline = lines.first { $0.count > 3 && $0.rangeOfCharacter(from: .letters) != nil } ?? "Event"
        var out: [FlyerEvent] = []
        var seen = Set<Date>()
        for (i, line) in lines.enumerated() {
            let ns = line as NSString
            for m in det.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                guard let d = m.date, d > Date().addingTimeInterval(-86_400), !seen.contains(d) else { continue }
                seen.insert(d)
                var title = ns.replacingCharacters(in: m.range, with: "").trimmingCharacters(in: CharacterSet.whitespaces.union(.punctuationCharacters))
                if title.count < 3 { title = i > 0 && !lines[i - 1].isEmpty ? lines[i - 1] : headline }
                let comps = Calendar.current.dateComponents([.hour, .minute], from: d)
                let allDay = m.duration == 0 && comps.hour == 12 && comps.minute == 0 && !line.lowercased().contains("noon") && !line.contains(":")
                let start = allDay ? Calendar.current.startOfDay(for: d) : d
                out.append(FlyerEvent(title: String(title.prefix(80)), start: start,
                                      end: start.addingTimeInterval(m.duration > 0 ? m.duration : (allDay ? 86_400 : 3600)), allDay: allDay, location: ""))
            }
        }
        return out
    }

    static func add(_ events: [FlyerEvent], calendar: EKCalendar?, board: TeamBoardRef?) async throws -> Int {
        let svc = CalendarService.shared
        await svc.requestAccess()
        var n = 0
        for f in events where f.include {
            let e = EKEvent(eventStore: svc.store)
            e.title = f.title
            e.startDate = f.start
            e.endDate = f.end
            e.isAllDay = f.allDay
            if !f.location.isEmpty { e.location = f.location }
            e.notes = "Added by Keel from a scanned flyer."
            e.calendar = calendar ?? svc.store.defaultCalendarForNewEvents
            try svc.store.save(e, span: .thisEvent, commit: false)
            if let board {
                _ = try? await TeamAPI.change(board, ["op": "event_add", "title": f.title, "start": f.start.ISO8601Format(), "end": f.end.ISO8601Format()])
            }
            n += 1
        }
        try svc.store.commit()
        svc.invalidateEvents()
        return n
    }
}

struct FlyerScanView: View {
    @State private var events: [FlyerEvent] = []
    @State private var rawText = ""
    @State private var reading = false
    @State private var scanning = false
    @State private var picked: PhotosPickerItem?
    @State private var calendarId = ""
    @State private var boardId = ""
    @State private var result: String?
    @State private var error: String?
    @State private var showText = false

    private var writable: [EKCalendar] { CalendarService.shared.store.calendars(for: .event).filter(\.allowsContentModifications) }

    var body: some View {
        List {
            Section {
                #if !targetEnvironment(macCatalyst)
                if VNDocumentCameraViewController.isSupported {
                    Button("Scan a flyer or schedule", systemImage: "doc.viewfinder") { scanning = true }
                }
                #endif
                PhotosPicker(selection: $picked, matching: .images) { Label("Choose a photo or screenshot", systemImage: "photo") }
            } footer: {
                Text("School flyers, church bulletins, sports schedules, invitations. Keel reads them on this iPhone and finds every date.")
            }

            if reading {
                Section { HStack { ProgressView(); Text("Reading the flyer…") } }
            }
            if let result {
                Section { Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(DS.Palette.calm) }
            }
            if !events.isEmpty {
                Section {
                    ForEach($events) { $e in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle("", isOn: $e.include).labelsHidden()
                                TextField("Title", text: $e.title).font(DS.Font.headline)
                            }
                            Toggle("All day", isOn: $e.allDay).font(DS.Font.caption)
                            DatePicker("Starts", selection: $e.start, displayedComponents: e.allDay ? [.date] : [.date, .hourAndMinute]).font(DS.Font.caption)
                            if !e.allDay { DatePicker("Ends", selection: $e.end, in: e.start..., displayedComponents: [.date, .hourAndMinute]).font(DS.Font.caption) }
                            TextField("Location", text: $e.location).font(DS.Font.caption)
                        }
                        .opacity(e.include ? 1 : 0.45)
                    }
                    .onDelete { events.remove(atOffsets: $0) }
                } header: { Text("Found \(events.count) event\(events.count == 1 ? "" : "s")") } footer: { Text("Check the dates before adding. Untick anything you don't need.") }

                Section {
                    Picker("Calendar", selection: $calendarId) {
                        Text("Default").tag("")
                        ForEach(writable, id: \.calendarIdentifier) { Text($0.title).tag($0.calendarIdentifier) }
                    }
                    if !TeamAPI.boards.isEmpty {
                        Picker("Family calendar too", selection: $boardId) {
                            Text("No").tag("")
                            ForEach(TeamAPI.boards) { Text($0.name).tag($0.id) }
                        }
                    }
                    Button("Add \(events.filter(\.include).count) to my calendar", systemImage: "calendar.badge.plus") { Task { await add() } }
                        .disabled(events.filter(\.include).isEmpty)
                }
            } else if !rawText.isEmpty && !reading {
                Section { Text("No dates found in this one. Try a sharper photo, or one with the dates in view.").foregroundStyle(DS.Palette.inkSoft) }
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
            if !rawText.isEmpty {
                Section { DisclosureGroup("Text Keel read", isExpanded: $showText) { Text(rawText).font(.caption).textSelection(.enabled) } }
            }
        }
        .navigationTitle("Scan a flyer")
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) { await read([img]) }
                picked = nil
            }
        }
        #if !targetEnvironment(macCatalyst)
        .fullScreenCover(isPresented: $scanning) { DocumentScanner { imgs in Task { await read(imgs) } }.ignoresSafeArea() }
        #endif
    }

    private func read(_ images: [UIImage]) async {
        reading = true; result = nil; error = nil
        let r = await FlyerReader.read(images)
        rawText = r.text
        events = r.events.sorted { $0.start < $1.start }
        reading = false
    }

    private func add() async {
        do {
            let cal = writable.first { $0.calendarIdentifier == calendarId }
            let board = TeamAPI.boards.first { $0.id == boardId }
            let n = try await FlyerReader.add(events, calendar: cal, board: board)
            result = "Added \(n) event\(n == 1 ? "" : "s")\(board == nil ? "" : " (and to \(board!.name))")."
            events = []
            Haptics.success()
        } catch {
            self.error = "Couldn't add to the calendar: \(error.localizedDescription). Check Keel's calendar access in Settings."
        }
    }
}
