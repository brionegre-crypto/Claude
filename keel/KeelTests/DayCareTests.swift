import XCTest
import SwiftData
@testable import Keel

/// The options from the wider research: overload guard, rest mode, kind progress, medication safety,
/// flyer reading, adaptive water, renewals and the daily highlight.
@MainActor
final class DayCareTests: XCTestCase {
    override func setUp() { UserDefaults.standard.set(true, forKey: "haptics.off") }   // no vibration engine in the test host
    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: "haptics.off")
        for k in [RestMode.untilKey, RestMode.daysKey, RestMode.reasonKey, DayLoad.undoKey, DailyHighlight.reviewKey, Drinks.adaptiveKey] {
            UserDefaults.standard.removeObject(forKey: k)
        }
        UserDefaults.standard.removeObject(forKey: "weather.highC." + BodyMath.dayKey(Date()))
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(for: TaskItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    // Overload guard: fixed-time tasks always stay, then pinned and important ones.
    func testKeepersPreferFixedPinnedImportant() throws {
        let c = try container()
        let ctx = c.mainContext
        let today = Calendar.current.startOfDay(for: Date())
        var tasks: [TaskItem] = []
        for i in 0..<12 {
            let t = TaskItem(title: "t\(i)", dueDate: today, priority: .none)
            ctx.insert(t); tasks.append(t)
        }
        tasks[3].dueDate = Calendar.current.date(bySettingHour: 15, minute: 0, second: 0, of: today)   // a fixed time
        tasks[5].isPinned = true
        tasks[7].priority = .high
        let keep = DayLoad.keepers(tasks, count: 3)
        XCTAssertEqual(keep.count, 3)
        XCTAssertFalse(keep.contains { $0.title == "t3" })           // timed: it stays where it is anyway, not a pick
        XCTAssertTrue(keep.contains { $0.title == "t5" })
        XCTAssertTrue(keep.contains { $0.title == "t7" })
    }

    // Lighten: everything else leaves today, no day gets more than its share, and undo puts it all back.
    func testLightenSpreadsAndUndoes() throws {
        let c = try container()
        let ctx = c.mainContext
        let today = Calendar.current.startOfDay(for: Date())
        var tasks: [TaskItem] = []
        for i in 0..<20 { let t = TaskItem(title: "t\(i)", dueDate: today); ctx.insert(t); tasks.append(t) }
        let keep = Array(tasks.prefix(3))
        let moved = DayLoad.lighten(tasks, keep: keep, ctx: ctx)
        XCTAssertEqual(moved, 17)
        XCTAssertEqual(DayLoad.todays(tasks).count, 3)
        let cap = max(3, TaskGoals.daily)
        let perDay = Dictionary(grouping: tasks.dropFirst(3)) { Calendar.current.startOfDay(for: $0.dueDate!) }
        XCTAssertTrue(perDay.values.allSatisfy { $0.count <= cap })
        XCTAssertTrue(perDay.keys.allSatisfy { $0 > today })
        DayLoad.undo(ctx: ctx)
        XCTAssertEqual(DayLoad.todays(tasks).count, 20)
    }

    // Rest mode: on, light, and rest days don't break a habit streak.
    func testRestModeKeepsHabitStreak() throws {
        // Pure streak logic, no database (a separate store here was flaky in the test host).
        let cal = Calendar.current
        let h = Habit(name: "Walk")
        h.currentStreak = 10; h.graceTokens = 0
        let threeDaysAgo = cal.date(byAdding: .day, value: -3, to: cal.startOfDay(for: Date()))!
        // Two missed days, no grace: the streak would reset…
        XCTAssertEqual(HabitEngine.liveStreak(h, lastDay: threeDaysAgo), 0)
        // …unless those were rest days.
        UserDefaults.standard.set([-2, -1].map { cal.date(byAdding: .day, value: $0, to: cal.startOfDay(for: Date()))!.timeIntervalSince1970 }, forKey: RestMode.daysKey)
        XCTAssertEqual(RestMode.restDaysBetween(threeDaysAgo, Date()), 2)
        XCTAssertEqual(HabitEngine.liveStreak(h, lastDay: threeDaysAgo), 10)

        RestMode.start(days: 2, reason: .sick)
        XCTAssertTrue(RestMode.isOn)
        XCTAssertEqual(Replanner.energyShare, 0.4)
        RestMode.end()
        XCTAssertFalse(RestMode.isOn)
    }

    // Kind progress never says "0-day streak".
    func testKindProgressNeverShames() throws {
        let line = KindProgress.line(done: [])
        XCTAssertFalse(line.text.contains("0"))
        XCTAssertFalse(line.text.lowercased().contains("streak"))
        let c = try container()
        let ctx = c.mainContext
        let t = TaskItem(title: "done"); t.isDone = true; t.completedAt = Date(); ctx.insert(t)
        XCTAssertTrue(KindProgress.line(done: [t]).text.contains("1"))
        XCTAssertEqual(KindProgress.activeDays([Date(), Date(), Date().addingTimeInterval(-86_400)], days: 7), 2)
    }

    // Medication safety: names, refills, and finding where one label names another (or its class).
    func testMedSafetyMatching() {
        XCTAssertEqual(MedSafety.searchName("Adderall XR 20 mg tablet"), "adderall xr")
        XCTAssertEqual(MedSafety.searchName("Sertraline 50mg"), "sertraline")
        let a = MedSafety.DrugLabel(query: "phenelzine", names: ["phenelzine", "nardil"], classes: ["monoamine oxidase inhibitor"],
                                   text: "drug interactions. do not use with sympathomimetic amines, including amphetamines. contraindicated with ssris.")
        let b = MedSafety.DrugLabel(query: "adderall", names: ["amphetamine aspartate", "adderall", "amphetamines"], classes: ["central nervous system stimulant"],
                                   text: "do not use within 14 days of a maoi.")
        let f = MedSafety.pairs(b, a)
        XCTAssertNotNil(f)
        XCTAssertTrue(f!.excerpt.contains("maoi"))
        let none = MedSafety.DrugLabel(query: "vitamin d", names: ["cholecalciferol"], classes: [], text: "no known interactions.")
        XCTAssertNil(MedSafety.pairs(none, a))
        XCTAssertNil(MedSafety.pairs(a, none))
    }

    func testRefillDaysLeft() throws {
        let c = try ModelContainer(for: Medication.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let m = Medication(name: "X", times: [480, 1200])
        c.mainContext.insert(m)
        XCTAssertNil(MedSafety.daysLeft(m))
        m.pillsLeft = 13
        XCTAssertEqual(MedSafety.daysLeft(m), 6)
    }

    // Flyer reading without AI: dates and the words beside them.
    func testFlyerFallbackFindsEvents() {
        let year = Calendar.current.component(.year, from: Date()) + 1
        let text = """
        Lincoln Elementary
        Winter Concert — December 12, \(year) at 6:30 PM
        Bake sale January 9, \(year + 1) 3:00 PM
        """
        let events = FlyerReader.fallback(text)
        XCTAssertEqual(events.count, 2)
        XCTAssertTrue(events[0].title.contains("Winter Concert"))
        XCTAssertEqual(Calendar.current.component(.hour, from: events[0].start), 18)
        XCTAssertFalse(events[0].allDay)
    }

    // Water: more on a hot day, nothing extra when adaptive is off.
    func testAdaptiveWaterGoal() {
        UserDefaults.standard.set(33.0, forKey: "weather.highC." + BodyMath.dayKey(Date()))
        if KeelWeather.shared.today == nil {
            XCTAssertTrue(Drinks.extras.contains { $0.ml == 750 })
            XCTAssertGreaterThanOrEqual(Drinks.goal, Drinks.baseGoal + 750)
        }
        UserDefaults.standard.set(false, forKey: Drinks.adaptiveKey)
        XCTAssertEqual(Drinks.goal, Drinks.baseGoal)
    }

    // Renewals: a monthly subscription with no date in the email still gets its next renewal.
    func testSubscriptionExpectedNext() throws {
        let lastMonth = Calendar.current.date(byAdding: .day, value: -20, to: Date())!
        let s = Subscription(name: "Stream", amount: 9.99, lastCharged: lastMonth)
        let next = try XCTUnwrap(s.expectedNext)
        XCTAssertGreaterThan(next, Date())
        XCTAssertLessThan(next, Date().addingTimeInterval(12 * 86_400))
    }

    // Daily highlight: "keep it coming" spaces it out further each time; "done" retires it.
    func testHighlightSpacing() {
        let p = DailyHighlight.Pick(id: "hl:test", text: "x", source: "y", day: BodyMath.dayKey(Date()))
        DailyHighlight.answer(p, .keep)
        let first = DailyHighlight.reviews["hl:test"]!
        DailyHighlight.answer(p, .keep)
        let second = DailyHighlight.reviews["hl:test"]!
        XCTAssertGreaterThan(second.due, first.due)
        XCTAssertEqual(second.step, 1)
        DailyHighlight.answer(p, .retire)
        XCTAssertGreaterThan(DailyHighlight.reviews["hl:test"]!.due, Date().addingTimeInterval(1_000 * 86_400).timeIntervalSince1970)
    }

    // Focus together: a link opens a matching session; a stale or bogus one doesn't.
    func testFocusTogetherLink() {
        let until = Date().addingTimeInterval(25 * 60)
        let url = FocusTogether.link(until: until, what: "Taxes")
        XCTAssertTrue(FocusTogether.accept(url))
        XCTAssertEqual(FocusTogether.partner?.what, "Taxes")
        FocusTogether.clearPartner()
        XCTAssertNil(FocusTogether.partner)
        XCTAssertFalse(FocusTogether.accept(URL(string: "com.keel.app://focuswith?name=A&until=1")!))
    }
}

/// The four areas: food labels, pause friction and passes.
@MainActor
final class HeadingAreasTests: XCTestCase {
    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: PauseLog.key)
        UserDefaults.standard.removeObject(forKey: PauseLog.passKey + "testapp")
    }

    func testPauseGetsLongerAndPassStopsLoop() {
        UserDefaults.standard.removeObject(forKey: PauseLog.key)
        for _ in 0..<3 { PauseLog.record("TestApp") }
        XCTAssertEqual(PauseLog.seconds(for: "TestApp"), 6)
        PauseLog.record("TestApp"); PauseLog.record("TestApp")
        XCTAssertEqual(PauseLog.todayCount("testapp"), 5)
        XCTAssertEqual(PauseLog.seconds(for: "TestApp"), 12)
        XCTAssertFalse(PauseLog.hasPass("TestApp"))
        PauseLog.decide("TestApp", wentBack: false)
        XCTAssertTrue(PauseLog.hasPass("testapp"))
        PauseLog.record("TestApp"); PauseLog.decide("TestApp", wentBack: true)
        let s = PauseLog.week().first { $0.app == "testapp" }
        XCTAssertEqual(s?.reached, 6)
        XCTAssertEqual(s?.wentBack, 1)
        XCTAssertEqual(PauseLog.appURL("Instagram")?.scheme, "instagram")
    }

    func testFoodNumbersCheck() {
        var egg = NutritionFacts(); egg.calories = 72; egg.protein = 6.3; egg.carbs = 0.4; egg.fat = 4.8
        XCTAssertEqual(FoodCheck.check(egg, grams: 50), .checked)
        var bad = egg; bad.calories = 400
        XCTAssertTrue(FoodCheck.check(bad).isSuspicious)
        var sugary = NutritionFacts(); sugary.calories = 100; sugary.protein = 0; sugary.carbs = 20; sugary.fat = 1; sugary.sugar = 30
        XCTAssertTrue(FoodCheck.check(sugary).isSuspicious)
        var heavy = egg; heavy.protein = 40
        XCTAssertTrue(FoodCheck.check(heavy, grams: 30).isSuspicious)
        var oats = NutritionFacts(); oats.calories = 150; oats.protein = 5; oats.carbs = 27; oats.fat = 3; oats.fiber = 4   // a real label
        XCTAssertEqual(FoodCheck.check(oats, grams: 40), .checked)
        XCTAssertEqual(FoodCheck.check(NutritionFacts()), .unchecked)
    }
}

/// Build 250: theme days, jobs, checklists, links and printing.
@MainActor
final class ThemesAndJobsTests: XCTestCase {
    func testRoutineRunsOnItsDays() {
        var r = Routine(name: "Bathroom day", icon: "shower.fill", steps: [])
        XCTAssertTrue(r.runs())                                    // no days: every day
        let today = Calendar.current.component(.weekday, from: Date())
        r.days = [today]
        XCTAssertTrue(r.runs())
        r.days = [today % 7 + 1]
        XCTAssertFalse(r.runs())
        // Old saved routines (no days field) still decode.
        let old = #"{"id":"\#(UUID().uuidString)","name":"Morning","icon":"sunrise.fill","steps":[]}"#
        XCTAssertNotNil(try? JSONDecoder().decode(Routine.self, from: Data(old.utf8)))
    }

    func testThemeNames() {
        XCTAssertEqual(ThemeDays.themeName(for: "Clean The Bathroom"), "Bathroom day")
        XCTAssertEqual(ThemeDays.themeName(for: "Living room"), "Living room day")
        XCTAssertEqual(ThemeDays.icon(for: "Bathroom day"), "shower.fill")
        let d = ThemeDays.nextDate(weekday: 2)
        XCTAssertEqual(Calendar.current.component(.weekday, from: d), 2)
        XCTAssertLessThan(d.timeIntervalSinceNow, 7 * 86_400)
    }

    func testJobsGroupSameListAndTags() throws {
        let c = try ModelContainer(for: TaskItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = c.mainContext
        func task(_ title: String, list: String, tags: [String] = []) -> TaskItem {
            let t = TaskItem(title: title); t.listName = list; t.tags = tags; ctx.insert(t); return t
        }
        let tasks = [task("Sweep", list: "Clean The Bathroom"), task("Call Sam", list: "Inbox"),
                     task("Mop", list: "Clean The Bathroom"), task("Towels", list: "Clean The Bathroom"),
                     task("Shower", list: "Inbox", tags: ["~job:Get ready"]), task("Dress", list: "Inbox", tags: ["~job:Get ready"]),
                     task("Pay rent", list: "Home"), task("Two only", list: "Errands"), task("Two only b", list: "Errands")]
        let items = DayJobs.group(tasks)
        let jobs = items.compactMap { if case .job(let n, let ts) = $0 { return (n, ts.count) }; return nil }
        XCTAssertTrue(jobs.contains { $0.0 == "Clean The Bathroom" && $0.1 == 3 })
        XCTAssertTrue(jobs.contains { $0.0 == "Get ready" && $0.1 == 2 })
        XCTAssertFalse(jobs.contains { $0.0 == "Errands" })        // two from a list don't make a job
        XCTAssertEqual(items.count, 6)                             // 9 tasks → 6 lines
        // Timed tasks group only when close together.
        let day = Calendar.current.startOfDay(for: Date())
        func at(_ h: Int, _ m: Int, _ title: String, _ list: String) -> TaskItem { let t = task(title, list: list); t.dueDate = Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: day); return t }
        let bed = [at(21, 30, "Magnesium", "Bedtime"), at(21, 40, "Alarm", "Bedtime"), at(21, 50, "Journal", "Bedtime")]
        let spread = [at(8, 0, "Plants", "House"), at(13, 0, "Landlord", "House"), at(20, 0, "Gym clothes", "House")]
        let timedItems = DayJobs.group(bed + spread)
        XCTAssertEqual(timedItems.count, 4)                        // one Bedtime job + three separate House tasks
        let kw = DayJobs.keywordGroups([task("Pick up dry cleaning", list: "x"), task("Buy milk at the store", list: "x"), task("Write report", list: "x")])
        XCTAssertEqual(kw.first?.0, "Errands")
    }

    func testChecklistStarterAndTitle() {
        XCTAssertEqual(ChecklistAI.title(from: "I need to clean out my shed."), "Clean out my shed")
        let shed = ChecklistAI.starter(for: "I need to clean out my shed")
        XCTAssertGreaterThanOrEqual(shed.items.count, 6)
        XCTAssertTrue(shed.items.contains { $0.lowercased().contains("donate") })
        XCTAssertGreaterThanOrEqual(ChecklistAI.starter(for: "something unusual").items.count, 3)
    }

    func testImportLinkRoundTripAndRefusals() {
        let d = ChecklistDraft(title: "Clean out the shed", items: ["Get bins", "Sort", "Sweep"])
        let url = KeelImport.link(d, kind: .theme, days: [7])
        XCTAssertEqual(url.scheme, "com.keel.app"); XCTAssertEqual(url.host, "add")
        let p = KeelImport.parse(url)
        XCTAssertEqual(p?.t, "Clean out the shed"); XCTAssertEqual(p?.i.count, 3); XCTAssertEqual(p?.k, .theme); XCTAssertEqual(p?.d, [7])
        XCTAssertNil(KeelImport.parse(URL(string: "com.keel.app://add?c=notbase64!!")!))
        XCTAssertNil(KeelImport.parse(URL(string: "com.keel.app://add")!))
    }

    func testChecklistPDF() {
        let one = ChecklistPrint.pdf(title: "Shed", lines: [.init(text: "Sort"), .init(text: "Done", done: true), .init(text: "Section", heading: true)])
        XCTAssertTrue(one.starts(with: Data("%PDF".utf8)))
        let many = ChecklistPrint.pdf(title: "Long", lines: (1...120).map { .init(text: "Step \($0)") })
        let pages = CGPDFDocument(CGDataProvider(data: many as CFData)!)?.numberOfPages ?? 0
        XCTAssertGreaterThan(pages, 1)
    }
}

/// Weekly, monthly and yearly goals.
@MainActor
final class PeriodGoalsTests: XCTestCase {
    func testPeriodsAndProgress() throws {
        // Pure logic, no database (a separate store in the test host was flaky).
        func goal(_ title: String, _ h: GoalHorizon, target: Double? = nil, unit: String? = nil, start: Date? = nil) -> Goal {
            let g = Goal(title: title, area: .growth); g.horizon = h.rawValue; g.periodStart = start ?? h.start(); g.target = target; g.unit = unit; return g
        }
        let w = goal("Work out", .week, target: 3, unit: "times")
        XCTAssertEqual(PeriodGoals.progressText(w), "0 of 3 times")
        w.current = 2; XCTAssertFalse(PeriodGoals.isDone(w)); w.current = 3; XCTAssertTrue(PeriodGoals.isDone(w))
        let m = goal("Pay off the card", .month)
        XCTAssertFalse(PeriodGoals.isDone(m)); m.doneAt = Date(); XCTAssertTrue(PeriodGoals.isDone(m))
        let old = goal("Read", .week, start: GoalHorizon.week.previousStart())
        let all = [w, m, old]
        XCTAssertEqual(PeriodGoals.goals(all, .week).map(\.title), ["Work out"])
        XCTAssertEqual(PeriodGoals.goals(all, .month).count, 1)
        XCTAssertEqual(PeriodGoals.goals(all, .year).count, 0)
        XCTAssertEqual(PeriodGoals.unfinishedLast(all, .week).map(\.title), ["Read"])
        old.periodStart = GoalHorizon.week.start()                 // carried over
        XCTAssertEqual(PeriodGoals.goals(all, .week).count, 2)
        XCTAssertTrue(GoalHorizon.year.start() <= Date() && GoalHorizon.year.end() > Date())
    }

}

/// Snap a meal on a real photo (run with TEST_RUNNER_KEEL_MEAL_PHOTO=/path/to.jpg): prints what each reader finds.
@MainActor
final class MealPhotoTests: XCTestCase {
    func testReadsAMealPhoto() async throws {
        guard let path = ProcessInfo.processInfo.environment["KEEL_MEAL_PHOTO"], let img = UIImage(contentsOfFile: path) else {
            throw XCTSkip("no meal photo given")
        }
        let old = await MealVision.onDevice(img)
        print("MEAL old labels:", old.map { "\($0.food.name) \(Int($0.food.facts.calories ?? 0)) kcal" })
        print("MEAL appleCanSee:", MealVision.appleCanSee)
        guard MealVision.appleCanSee else { throw XCTSkip("Apple Intelligence can't read photos here") }
        let new = await MealVision.withApple(img)
        for d in new {
            print("MEAL apple:", d.food.name, "|", d.food.serving, "|", Int(d.food.grams ?? 0), "g |", Int(d.food.facts.calories ?? 0), "kcal | P",
                  Int(d.food.facts.protein ?? 0), "C", Int(d.food.facts.carbs ?? 0), "F", Int(d.food.facts.fat ?? 0), "| conf", d.confidence)
        }
        XCTAssertFalse(new.isEmpty, "Apple Intelligence found nothing on a plate of food")
    }
}

/// Every notification Keel sends opens a real screen when tapped.
@MainActor
final class NotificationRouteTests: XCTestCase {
    func testEveryNotificationLinkOpensAScreen() {
        // Each deeplink a Keel notification carries (see the userInfo of every UNMutableNotificationContent).
        let links = ["today", "inbox", "focus", "resume", "review", "autopilot", "money", "claude-drafts", "leaving", "journal",
                     "tool/goals", "tool/body", "tool/gifts", "tool/meds", "tool/coach", "note/\(UUID().uuidString)"]
        for l in links {
            let url = URL(string: "com.keel.app://\(l)")!
            XCTAssertTrue(AppRouter.shared.handle(url), "a notification linking to \(l) would open nothing")
        }
    }

    func testTapsPickTheRightScreen() {
        let task = UUID(), note = UUID()
        XCTAssertEqual(NotificationRoute.target(["taskId": task.uuidString]), .task(task))
        XCTAssertEqual(NotificationRoute.target(["medId": UUID().uuidString, "slot": 480]), .meds)
        XCTAssertEqual(NotificationRoute.target(["deeplink": "com.keel.app://inbox", "emailId": "acct:123"]), .email("acct:123"))
        XCTAssertEqual(NotificationRoute.target(["commitmentId": "c1"]), .promises)
        XCTAssertEqual(NotificationRoute.target(["water": true]), .water)
        XCTAssertEqual(NotificationRoute.target(["keel": "chat", "space": String(repeating: "a", count: 32)]), .chat(String(repeating: "a", count: 32)))
        XCTAssertEqual(NotificationRoute.target(["deeplink": "com.keel.app://note/\(note.uuidString)"]), .note(note))
        XCTAssertNil(NotificationRoute.target(["meetingEventId": "e1"]))         // meeting alerts keep their own handling
    }

    func testOpeningClosesWhatWasOpen() {
        let r = AppRouter.shared
        r.showSettings = true
        let id = UUID()
        NotificationRoute.open(["taskId": id.uuidString])
        XCTAssertFalse(r.showSettings, "Settings stayed open over the tapped task")
        let exp = expectation(description: "task opens")
        Task { @MainActor in
            for _ in 0..<20 where r.openTaskId != id { try? await Task.sleep(for: .milliseconds(50)) }
            XCTAssertEqual(r.openTaskId, id)
            XCTAssertEqual(r.tab, .tasks)
            r.openTaskId = nil
            exp.fulfill()
        }
        wait(for: [exp], timeout: 3)
    }
}
