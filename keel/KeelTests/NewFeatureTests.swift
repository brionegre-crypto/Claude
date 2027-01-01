import XCTest
import SwiftData
@testable import Keel

@MainActor
final class NewFeatureTests: XCTestCase {
    // Experiments: a clear difference is called real; identical days are not.
    func testExperimentVerdict() {
        let a = [80.0, 82, 79, 85, 81, 83, 84, 80], b = [62.0, 65, 60, 63, 61, 64, 66, 62]
        let r = ExperimentResult.analyse(a, b)!
        XCTAssertTrue(r.enough)
        XCTAssertLessThan(r.p, 0.05)
        XCTAssertGreaterThan(r.diff, 15)
        let same = ExperimentResult.analyse([70, 71, 69, 70, 72], [70, 69, 71, 70, 71])!
        XCTAssertGreaterThan(same.p, 0.2)
    }

    // Experiments: a balanced, shuffled plan.
    func testExperimentPlanBalanced() {
        let e = BodyExperiments.shared.start(question: "test", doIt: "a", skipIt: "b", outcome: .tide, days: 20)
        XCTAssertEqual(e.plan.filter { $0 }.count, 10)
        BodyExperiments.shared.delete(e)
    }

    // Adaptive calories: eating 2,500 a day while losing 0.5 kg a week means maintenance ≈ 3,050.
    func testAdaptiveCalories() throws {
        let container = try ModelContainer(for: FoodEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = container.mainContext
        var entries: [FoodEntry] = []
        for d in 0..<21 {
            var f = NutritionFacts(); f.calories = 2500
            let e = FoodEntry(name: "day \(d)", facts: f, meal: "lunch", verdict: .unknown)
            e.date = Date().addingTimeInterval(-Double(d) * 86_400)
            ctx.insert(e); entries.append(e)
        }
        var weights: [(Date, Double)] = []
        for i in 0..<5 {
            let daysAgo: Double = Double(20 - i * 5)
            let kg: Double = 90.0 - Double(i * 5) * (0.5 / 7.0)
            weights.append((Date().addingTimeInterval(-daysAgo * 86_400), kg))
        }
        let est = try XCTUnwrap(AdaptiveCalories.estimate(entries: entries, weights: weights))
        XCTAssertEqual(Double(est.maintenance), 3050, accuracy: 60)
        XCTAssertEqual(est.kgPerWeek, -0.5, accuracy: 0.05)
    }

    // Re-plan: a timed task 2 hours ago counts as slipped; one later today doesn't.
    func testReplannerSlipped() throws {
        let container = try ModelContainer(for: TaskItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = container.mainContext
        let cal = Calendar.current
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let past = TaskItem(title: "missed", dueDate: noon.addingTimeInterval(-2 * 3600))
        let future = TaskItem(title: "later", dueDate: noon.addingTimeInterval(4 * 3600))
        let yesterday = TaskItem(title: "overdue", dueDate: cal.startOfDay(for: Date()).addingTimeInterval(-86_400))
        [past, future, yesterday].forEach(ctx.insert)
        let slipped = Replanner.slipped([past, future, yesterday], now: noon).map(\.title)
        XCTAssertTrue(slipped.contains("missed"))
        XCTAssertTrue(slipped.contains("overdue"))
        XCTAssertFalse(slipped.contains("later"))
    }

    // Water shows in the units people use.
    func testWaterFormat() {
        let ml = Drinks.format(500)
        XCTAssertTrue(ml.hasSuffix("fl oz") || ml.hasSuffix("ml") || ml.hasSuffix("L"))
    }

    // Hold a routine → Delete: it goes, the others stay, and Undo puts it back in its place.
    func testDeleteRoutineAndUndo() {
        let saved = RoutineStore.all
        defer { RoutineStore.all = saved }
        let a = Routine(name: "Test A", icon: "sunrise.fill", steps: [.init(title: "One", minutes: 1)])
        let b = Routine(name: "Test B", icon: "list.bullet", steps: [.init(title: "Two", minutes: 1)])
        let c = Routine(name: "Test C", icon: "moon.stars.fill", steps: [])
        RoutineStore.all = [a, b, c]
        RoutineProgress.shared.delete(b)
        XCTAssertEqual(RoutineStore.all.map(\.id), [a.id, c.id])
        XCTAssertEqual(RoutineProgress.shared.routines.map(\.id), [a.id, c.id], "Today updates at once")
        UndoCenter.shared.performUndo()
        XCTAssertEqual(RoutineStore.all.map(\.id), [a.id, b.id, c.id])
    }

    // Gmail's list of changes: every added email, in order; anything else in the page is ignored.
    func testGmailAddedIds() {
        let page: [String: Any] = ["historyId": "9", "history": [
            ["id": "1", "messagesAdded": [["message": ["id": "m1"]], ["message": ["id": "m2"]]]],
            ["id": "2", "labelsAdded": [["message": ["id": "x"]]]],
            ["id": "3", "messagesAdded": [["message": ["id": "m3"]]]],
        ]]
        XCTAssertEqual(GmailProvider.addedIds(page), ["m1", "m2", "m3"])
        XCTAssertEqual(GmailProvider.addedIds([:]), [])
    }

    // The flashcard scheduler gives the same numbers as the reference project's own test.
    func testFSRSMatchesReference() {
        var m: FSRS.Memory?
        for (grade, days) in [(1, 0.0), (3, 0), (3, 1), (3, 3), (3, 8), (3, 21)] { m = FSRS.next(m, days: days, grade: grade) }
        XCTAssertEqual(m?.stability ?? 0, 53.62691, accuracy: 0.0001)
        XCTAssertEqual(m?.difficulty ?? 0, 6.3574867, accuracy: 0.0001)
        XCTAssertEqual(FSRS.recall(days: 10, stability: 10), 0.9, accuracy: 0.0001)
    }

    // Cards reviewed before the new scheduler keep the interval and due date they had reached.
    func testOldFlashcardsCarryOver() {
        let old = Flashcards.read("2.5|12.0|1000000000")
        XCTAssertEqual(old.memory?.stability ?? 0, 12, accuracy: 0.001)
        XCTAssertEqual(old.due.timeIntervalSince1970, 1_000_000_000, accuracy: 1)
        XCTAssertEqual(old.last?.timeIntervalSince1970 ?? 0, 1_000_000_000 - 12 * 86_400, accuracy: 1)
        XCTAssertNil(Flashcards.read(nil).memory)
    }

    // Every session, at every length: lines in order, never on top of each other, all said before the end.
    func testMeditationTiming() {
        for m in Meditation.all {
            for minutes in m.minutes {
                let total = Double(minutes * 60), cues = m.cues(seconds: total)
                XCTAssertGreaterThanOrEqual(cues.count, 3, "\(m.id) \(minutes)")
                XCTAssertEqual(cues.last?.text, m.lines.last?.text)
                for (a, b) in zip(cues, cues.dropFirst()) { XCTAssertGreaterThan(b.time, a.time + Meditation.spoken(a.text), "\(m.id) \(minutes)") }
                if let last = cues.last { XCTAssertLessThan(last.time + Meditation.spoken(last.text), total) }
            }
        }
    }

    func testBreathPatterns() {
        XCTAssertEqual(BreathPattern.find("box").rounds(minutes: 1), 4)
        XCTAssertEqual(BreathPattern.find("even").rounds(minutes: 1), 6)
        XCTAssertEqual(BreathPattern.find("no such one").id, "box")
    }

    func testRollups() {
        XCTAssertEqual(DBRollup.calculate(.sum, ["10", "2.5", ""]), "12.50")
        XCTAssertEqual(DBRollup.calculate(.average, ["10", "20"]), "15")
        XCTAssertEqual(DBRollup.calculate(.count, ["", "a"]), "2")
        XCTAssertEqual(DBRollup.calculate(.done, ["1", "Done", "", "In progress"]), "50%")
        XCTAssertEqual(DBRollup.calculate(.max, []), "")
        XCTAssertEqual(DBRollup.calculate(.list, ["a", "b", "a"]), "a, b")
    }

    func testDatabaseChartBars() {
        let status = DBProperty(name: "Status", kind: .status, options: ["Not started", "Done"])
        let cost = DBProperty(name: "Cost", kind: .number)
        let rows = [("Done", "5"), ("Done", "7"), ("Not started", "1"), ("", "2")].map { s, c -> Note in
            let n = Note(title: "row")
            if !s.isEmpty { n.props[status.id] = s }
            n.props[cost.id] = c
            return n
        }
        XCTAssertEqual(DBChart.bars(rows, by: status, sum: nil), [.init(id: "Not started", value: 1), .init(id: "Done", value: 2), .init(id: "Empty", value: 1)])
        XCTAssertEqual(DBChart.bars(rows, by: status, sum: cost).map(\.value), [1, 12, 2])
    }

    func testPageAliases() {
        let n = Note(title: "JavaScript")
        n.aliases = ["JS, ECMAScript", "js"]
        XCTAssertEqual(n.aliases, ["JS", "ECMAScript"])
        XCTAssertTrue(Note.named("ecmascript", in: [Note(title: "Other"), n]) === n)
        XCTAssertNil(Note.named("Java", in: [n]))
        n.aliases = []
        XCTAssertNil(n.props[Note.aliasKey])
    }

    // MARK: Exercises, training and recovery

    func testExerciseSteps() async {
        let bench = await ExerciseSteps.shared.steps(for: "bench-press")
        XCTAssertFalse(bench.isEmpty, "the steps file is in the app")
        XCTAssertGreaterThan(ExerciseLibrary.all.count, 1300)
        XCTAssertLessThan(ExerciseLibrary.core.count, ExerciseLibrary.all.count)
    }

    func testPersonalRecords() {
        func s(_ day: Double, _ sets: [LiftSet]) -> StrengthSession {
            StrengthSession(name: "x", start: Date(timeIntervalSince1970: day * 86_400), exercises: [LoggedExercise(exerciseId: "bench-press", sets: sets)])
        }
        let r = ExerciseRecord.all(in: [s(2, [LiftSet(reps: 3, weight: 100, done: true)]),
                                        s(1, [LiftSet(reps: 10, weight: 80, done: true), LiftSet(reps: 5, weight: 200, done: true, warmup: true), LiftSet(reps: 1, weight: 300)])])
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r[0].heaviest, 100)
        XCTAssertEqual(r[0].mostReps, 10)
        XCTAssertEqual(r[0].bestSetVolume, 800)
        XCTAssertEqual(r[0].oneRepMax, 110, accuracy: 0.01)
        XCTAssertEqual(r[0].times, 2)
    }

    // Workouts saved before notes existed still open.
    func testOldWorkoutsDecode() throws {
        let old = #"[{"id":"6B29FC40-CA47-1067-B31D-00DD010662DA","name":"Push","start":0,"exercises":[]}]"#
        let s = try JSONDecoder().decode([StrengthSession].self, from: Data(old.utf8))
        XCTAssertNil(s[0].note)
    }

    func testIntervalPhases() {
        let p = IntervalPlan(name: "x", warmup: 60, work: 20, rest: 10, rounds: 3, cooldown: 30)
        XCTAssertEqual(p.phases.map(\.kind), [.warmup, .work, .rest, .work, .rest, .work, .cooldown])
        XCTAssertEqual(p.total, 170)
        XCTAssertEqual(p.phase(at: 60)?.kind, .work)
        XCTAssertNil(p.phase(at: 170))
        for b in IntervalPlan.builtIn { XCTAssertLessThan(b.phases.count, 40, b.name) }
    }

    func testRecoveryTime() {
        XCTAssertLessThan(RecoveryTime.hours(strain: 30, tide: 50), 14)
        XCTAssertGreaterThan(RecoveryTime.hours(strain: 70, tide: 20), RecoveryTime.hours(strain: 70, tide: 80))
        XCTAssertLessThanOrEqual(RecoveryTime.hours(strain: 100, tide: 10), 72)
        XCTAssertNil(RecoveryTime.readyAt(days: [], sessions: [], tide: 60))
    }

    func testSleepConsistency() {
        let cal = Calendar.current, start = cal.startOfDay(for: Date())
        func night(_ i: Int, _ shift: Double) -> BodyDay {
            var d = BodyDay(day: cal.date(byAdding: .day, value: -i, to: start)!)
            d.asleep = 450
            d.wake = cal.date(bySettingHour: 7, minute: 0, second: 0, of: d.day)!.addingTimeInterval(shift * 60)
            d.bedtime = cal.date(bySettingHour: 23, minute: 40, second: 0, of: cal.date(byAdding: .day, value: -1, to: d.day)!)!.addingTimeInterval(shift * 60)
            return d
        }
        XCTAssertEqual(SleepConsistency.result((0..<8).reversed().map { night($0, 0) })?.score, 100)
        // 40 minutes either way crosses midnight and still counts as 40, not 23 hours.
        let r = SleepConsistency.result((0..<8).reversed().map { night($0, $0 % 2 == 0 ? 40 : -40) })
        XCTAssertEqual(r?.bedSpread, 40)
        XCTAssertNil(SleepConsistency.result([night(0, 0)]))
    }

    func testWeekPlanProgress() {
        let week = WeekPlan.week(), key = BodyMath.dayKey(week.start)
        var d = BodyDay(day: week.start); d.asleep = 480; d.need = 8; d.workouts = [BodyWorkout(name: "Strength", start: week.start, minutes: 45, kcal: nil, swell: 40)]
        func p(_ k: WeekTarget.Kind, _ goal: Int, _ habit: String? = nil) -> WeekPlan.Progress {
            WeekPlan.progress(WeekTarget(kind: k, goal: goal, habit: habit), in: week, days: [d], strengthStarts: [week.start], journal: [key: ["Alcohol"]])
        }
        XCTAssertEqual(p(.sleepNights, 5).done, 1)
        XCTAssertEqual(p(.workoutMinutes, 45).met, true)
        XCTAssertEqual(p(.strength, 2).done, 1, "logged in Keel and on the Watch is one workout")
        XCTAssertTrue(p(.avoid, 1, "Alcohol").met)
        XCTAssertFalse(p(.avoid, 0, "Alcohol").met)
    }

    func testPreferredDevice() {
        let a = Calendar.current.startOfDay(for: Date()), b = a.addingTimeInterval(-86_400)
        var raw = BodyRaw()
        raw.hr = [.init(start: a, end: a, value: 60, source: "Watch"), .init(start: a, end: a, value: 90, source: "Ring"), .init(start: b, end: b, value: 70, source: "Ring")]
        XCTAssertEqual(raw.preferring("Watch").hr.map(\.value), [60, 70])
        XCTAssertEqual(raw.preferring(nil).hr.count, 3)
        XCTAssertEqual(raw.preferring("Gone").hr.count, 3)
    }

    // MARK: Bringing tasks in

    func testTodoistImport() {
        let csv = """
        TYPE,CONTENT,DESCRIPTION,PRIORITY,INDENT,AUTHOR,RESPONSIBLE,DATE,DATE_LANG,TIMEZONE
        section,Shopping,,,,,,,,
        task,Buy milk @errands,Two pints,1,1,,,2030-05-01,en,
        task,Ordinary,,4,1,,,every mon at 9am,en,
        task,Small step,,4,2,,,,en,
        note,A comment,,,,,,,,
        """
        let r = TaskImport.read(csv, fileName: "Groceries [2203].csv")
        XCTAssertEqual(r.source, .todoist)
        XCTAssertEqual(r.tasks.map(\.title), ["Buy milk", "Ordinary"])
        XCTAssertEqual(r.tasks[0].priority, .high)
        XCTAssertEqual(r.tasks[0].tags, ["errands"])
        XCTAssertEqual(r.tasks[0].list, "Groceries")
        XCTAssertEqual(r.tasks[1].priority, TaskPriority.none, "Todoist's 4 is an ordinary task")
        XCTAssertEqual(r.tasks[1].repeats?.weekdays, [2])
        XCTAssertEqual(r.tasks[1].due.map { Calendar.current.component(.hour, from: $0) }, 9)
        XCTAssertEqual(r.tasks[1].steps, ["Small step"])
    }

    func testTickTickImport() {
        let csv = """
        "Date: 2026-01-01+0000"
        "Version: 7.1"
        "Folder Name","List Name","Title","Kind","Tags","Content","Is Check list","Start Date","Due Date","Reminder","Repeat","Priority","Status","taskId","parentId"
        "","Home","Fix tap","CHECKLIST","diy","▪Buy washer\n▫Fit it","Y","","2030-05-01T09:00:00+0000","","FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH","5","0","1",""
        "","Home","Call shop","TEXT","","","N","","","","","0","0","2","1"
        "","Home","Old","TEXT","","","N","","","","","0","2","3",""
        """
        let r = TaskImport.read(csv)
        XCTAssertEqual(r.source, .tickTick)
        XCTAssertEqual(r.tasks.map(\.title), ["Fix tap", "Old"])
        XCTAssertEqual(r.tasks[0].steps, ["Buy washer", "Fit it", "Call shop"])
        XCTAssertEqual(r.tasks[0].doneSteps, [0])
        XCTAssertEqual(r.tasks[0].repeats, Recurrence(frequency: .weekly, interval: 2, weekdays: [2, 5]))
        XCTAssertTrue(r.tasks[1].done)
    }

    func testPastedList() {
        let r = TaskImport.read("Home:\n- [ ] Paint door\n\t- [x] Buy brush\n- [x] Mow lawn\nCall Sam, then email").tasks
        XCTAssertEqual(r.map(\.title), ["Paint door", "Mow lawn", "Call Sam, then email"])
        XCTAssertEqual(r[0].list, "Home")
        XCTAssertEqual(r[0].doneSteps, [0])
        XCTAssertTrue(r[1].done)
    }

    func testRepeatWords() {
        XCTAssertEqual(TaskImport.repeatRule("every other week")?.interval, 2)
        XCTAssertEqual(TaskImport.repeatRule("every weekday"), .weekdaysOnly)
        XCTAssertEqual(TaskImport.repeatRule("every! 3 days")?.fromCompletion, true)
        XCTAssertEqual(TaskImport.repeatRule("every month")?.frequency, .monthly)
        XCTAssertNil(TaskImport.repeatRule("tomorrow"))
    }

    // MARK: Budget

    func testBudgetNumbers() {
        XCTAssertEqual(Budget.number("$1,234.50"), 1234.5)
        XCTAssertEqual(Budget.number("1.234,50"), 1234.5)
        XCTAssertEqual(Budget.number("1,234"), 1234)
        XCTAssertEqual(Budget.number("12,5"), 12.5)
        XCTAssertEqual(Budget.number("(20.00)"), -20)
        XCTAssertNil(Budget.number(""))
    }

    func testBankStatement() {
        let cats = BudgetCategory.starters
        let one = [["Date", "Description", "Amount"], ["05/01/2026", "STARBUCKS #1234", "-4.50"], ["05/02/2026", "PAYROLL", "2000"], ["05/03/2026", "TRADER JOE'S", "-32.10"]]
        let a = Budget.statement(one, categories: cats, learned: [:])
        XCTAssertEqual(a.map(\.amount), [4.5, 32.1])
        XCTAssertEqual(a.map(\.category), ["eating", "groceries"])
        let two = [["Date", "Details", "Debit", "Credit"], ["2026-05-01", "Vegas hotel", "90.00", ""], ["2026-05-02", "Refund", "", "10.00"]]
        let b = Budget.statement(two, categories: cats, learned: ["vegas hotel": "fun"])
        XCTAssertEqual(b.map(\.amount), [90])
        XCTAssertEqual(b[0].category, "fun")
        XCTAssertEqual(Budget.category(for: "Vegas hotel", in: cats, learned: [:]), "other", "gas isn't in Vegas")
        XCTAssertTrue(Budget.fresh(a, existing: a).isEmpty)
        XCTAssertEqual(Budget.fresh(a + a, existing: a).count, 2)
    }

    // MARK: Training one set at a time

    private func workout() -> StrengthSession {
        StrengthSession(name: "x", exercises: [LoggedExercise(exerciseId: "bench-press", sets: (0..<3).map { _ in LiftSet(reps: 8, weight: 100) }),
                                               LoggedExercise(exerciseId: "push-up", sets: (0..<3).map { _ in LiftSet(reps: 10, weight: 0) }),
                                               LoggedExercise(exerciseId: "plank", sets: [LiftSet(reps: 30, weight: 0)])])
    }

    func testWorkoutFlowOrder() {
        var s = workout()
        XCTAssertEqual(WorkoutFlow.next(s), .init(exercise: 0, set: 0))
        s.exercises[0].sets[0].reps = 6; s.exercises[0].sets[0].weight = 105
        WorkoutFlow.complete(&s, .init(exercise: 0, set: 0))
        XCTAssertEqual(s.exercises[0].sets[2].weight, 105, "what you used carries on")
        XCTAssertEqual(s.exercises[0].sets[2].reps, 6)
        XCTAssertEqual(WorkoutFlow.next(s, from: 2), .init(exercise: 2, set: 0))
        WorkoutFlow.complete(&s, .init(exercise: 2, set: 0))
        XCTAssertEqual(WorkoutFlow.next(s, from: 2), .init(exercise: 0, set: 1), "goes back for what you skipped")
        for e in s.exercises.indices { for i in s.exercises[e].sets.indices { s.exercises[e].sets[i].done = true } }
        XCTAssertNil(WorkoutFlow.next(s))
        XCTAssertEqual(WorkoutFlow.counts(s).done, 7)
        XCTAssertNil(WorkoutFlow.next(StrengthSession(name: "empty")))
    }

    func testShorterAndLighter() {
        let s = WorkoutFlow.shorter(workout())
        XCTAssertEqual(s.exercises.map(\.sets.count), [2, 2])
        let l = WorkoutFlow.lighter(workout(), step: 5)
        XCTAssertEqual(l.exercises[0].sets[0].weight, 85)
        XCTAssertEqual(l.exercises[1].sets[0].weight, 0)
    }

    func testWorkoutDraftSurvives() {
        let old = UserDefaults.standard.data(forKey: WorkoutDraft.key)
        defer { UserDefaults.standard.set(old, forKey: WorkoutDraft.key) }
        var s = workout(); s.exercises[0].sets[0].done = true
        WorkoutDraft.save(s)
        XCTAssertEqual(WorkoutDraft.current?.exercises[0].sets[0].done, true)
        s.start = Date().addingTimeInterval(-86_400); WorkoutDraft.save(s)
        XCTAssertNil(WorkoutDraft.current)
        XCTAssertFalse(SettingsSync.syncs(WorkoutDraft.key))
    }

    @MainActor func testUnfinishedWorkoutIsKept() {
        let old = UserDefaults.standard.data(forKey: WorkoutDraft.key), history = StrengthStore.sessions
        defer { UserDefaults.standard.set(old, forKey: WorkoutDraft.key); StrengthStore.sessions = history }
        var s = workout(); s.exercises[0].sets[0].done = true
        s.start = Date().addingTimeInterval(-86_400)
        WorkoutDraft.save(s)
        WorkoutDraft.settle(keeping: s.id)
        XCTAssertFalse(StrengthStore.sessions.contains(where: { $0.id == s.id }), "still open")
        WorkoutDraft.settle()
        let kept = StrengthStore.sessions.first(where: { $0.id == s.id })
        XCTAssertNotNil(kept)
        XCTAssertLessThan(kept?.minutes ?? 999, 30, "the hours since don't count")
        XCTAssertNil(UserDefaults.standard.data(forKey: WorkoutDraft.key))
        var empty = workout(); empty.name = "nothing ticked"
        WorkoutDraft.save(empty); WorkoutDraft.settle()
        XCTAssertFalse(StrengthStore.sessions.contains(where: { $0.id == empty.id }))
    }

    func testSigningOutStaysOnThisDevice() {
        XCTAssertFalse(SettingsSync.syncs("icloud.sync"))
        XCTAssertFalse(SettingsSync.syncs("kitlocal.account.signedOut"))
        XCTAssertFalse(SettingsSync.syncs("backup.settingsRestored"))
        XCTAssertTrue(SettingsSync.syncs("onboarding.done"))
    }

    // MARK: Teams

    func testTeamTaskFollowsWhicheverSideMoved() {
        XCTAssertEqual(TeamLinks.move(agreed: false, here: false, there: false), .none)
        XCTAssertEqual(TeamLinks.move(agreed: false, here: true, there: false), .tellTeam(true))
        XCTAssertEqual(TeamLinks.move(agreed: false, here: false, there: true), .finishHere)
        XCTAssertEqual(TeamLinks.move(agreed: true, here: true, there: false), .reopenHere)
        XCTAssertEqual(TeamLinks.move(agreed: true, here: false, there: true), .tellTeam(false))
    }

    private func person(_ id: String, _ name: String) -> TeamPerson { TeamPerson(id: id, name: name, role: "member", pending: false, seen: 0, channels: []) }

    func testTeamMentions() {
        let people = [person("1", "Sam Lee"), person("2", "Jo Park"), person("3", "Jo Kim")]
        XCTAssertEqual(TeamMentions.find("Thanks @Sam", people), ["1"])
        XCTAssertEqual(TeamMentions.find("@jo park can you?", people), ["2"])
        XCTAssertEqual(TeamMentions.find("@Jo can you?", people), [], "two people are called Jo")
        XCTAssertEqual(TeamMentions.find("write to me@samlee.com", people), [])
        XCTAssertEqual(TeamMentions.find("@everyone lunch", people), ["all"])
        XCTAssertEqual(TeamMentions.suggest("hi @sa", people), ["Sam Lee"])
        XCTAssertNil(TeamMentions.typing("name@example"))
        XCTAssertEqual(TeamMentions.complete("hi @sa", with: "Sam Lee"), "hi @Sam Lee ")
    }

    func testTeamDatesKeepTheDay() {
        let d = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 23, minute: 30))!
        XCTAssertEqual(TeamDates.string(d), "2026-03-09")
        XCTAssertTrue(Calendar.current.isDate(TeamDates.day("2026-03-09")!, inSameDayAs: d))
        XCTAssertNil(TeamDates.day(""))
    }

    func testTeamReadsWhatTheServerSends() throws {
        let raw = """
        {"id":"t","kind":"team","name":"Studio","me":{"id":"u1","role":"member","notify":"mentions","share":{"count":true,"workouts":false,"health":false}},
         "settings":{"invite":"admins","channels":"members","link":"off","goal":0},
         "people":[{"id":"u1","name":"Sam Lee","role":"member","pending":false,"seen":1,"channels":[]}],
         "channels":[{"id":"general","name":"general","private":false,"people":[],"unread":4,"mentions":1,"last":null}],
         "tasks":[],"events":[],"changes":[],"locked":true,"waiting":[]}
        """
        let t = try JSONDecoder().decode(Team.self, from: Data(raw.utf8))
        XCTAssertEqual(t.badge, 1)
        XCTAssertFalse(t.mayInvite)
        XCTAssertTrue(t.mayAddChannels)
        XCTAssertFalse(t.channels![0].isPrivate)
    }

    func testDeletedMessagesGoUnlessAnswered() {
        func m(_ id: Int, gone: Bool = false, replies: Int = 0) -> TeamMessage {
            TeamMessage(id: id, by: "Sam Lee", uid: "1", text: "x", at: 0, item: nil, rev: id, thread: 0, edited: false, gone: gone, replies: replies, mentions: [], reactions: [])
        }
        let have = [m(1), m(2)]
        XCTAssertEqual(TeamChatView.merged(have, [m(3), m(1, gone: true)]).map(\.id), [2, 3])
        XCTAssertEqual(TeamChatView.merged(have, [m(2, gone: true, replies: 1)]).map(\.id), [1, 2])
    }

    func testSharedWorkoutLeavesPrivateWordsOut() {
        var s = StrengthSession(name: "Legs")
        s.note = "Slept badly"; s.feeling = 2
        s.exercises = [LoggedExercise(exerciseId: "x", sets: [LiftSet(reps: 5, weight: 100, done: true)], note: "knee sore")]
        let w = TeamTraining.details(s).workout!
        XCTAssertNil(w.note); XCTAssertNil(w.feeling)
        XCTAssertEqual(w.exercises[0].note, "")
        XCTAssertEqual(w.exercises[0].sets.count, 1)
    }

    func testSharedNamesNeverReplaceYours() {
        XCTAssertEqual(TeamAdopt.free("Legs", taken: []), "Legs")
        XCTAssertEqual(TeamAdopt.free("Legs", taken: ["Legs", "Legs 2"]), "Legs 3")
        XCTAssertFalse(TeamFiles.safe("../../etc/passwd").contains("/"))
        XCTAssertEqual(TeamFiles.safe(".."), "File")
    }

    func testTeamAlertsOpenTheRightPlace() {
        let id = String(repeating: "a", count: 32)
        XCTAssertEqual(NotificationRoute.target(["keel": "chat", "space": id, "channel": "c1"]), .channel(id, "c1"))
        XCTAssertEqual(NotificationRoute.target(["keel": "team", "space": id]), .team(id))
        XCTAssertEqual(ChatFromAlert.parse("\(id)/c1").channel, "c1")
        XCTAssertTrue(ChatFromAlert.parse("team:\(id)").isTeam)
    }

    // MARK: Dates, reminders and schedules

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testWrittenDaysStayTheSameDay() {
        XCTAssertEqual(LocalDay.string(at(2026, 12, 25, 23, 30)), "2026-12-25")
        XCTAssertEqual(LocalDay.string(at(2026, 12, 25, 0, 5)), "2026-12-25")
        XCTAssertEqual(LocalDay.date("2026-12-25"), at(2026, 12, 25))
        XCTAssertEqual(NotesDatabase.date(NotesDatabase.string(at(2026, 3, 1, 22))), at(2026, 3, 1))
        XCTAssertNil(LocalDay.date("2026-02-31"))
        XCTAssertNil(LocalDay.date("soon"))
        XCTAssertEqual(LocalDay.moment("2026-12-25"), at(2026, 12, 25))
        XCTAssertEqual(LocalDay.moment("2026-12-25T15:00"), at(2026, 12, 25, 15))
        XCTAssertEqual(LocalDay.moment("2026-12-25T15:00:00Z"), ISO8601DateFormatter().date(from: "2026-12-25T15:00:00Z"))
    }

    func testReminderSaysTheRightDay() {
        let due = at(2026, 12, 25, 15)
        XCTAssertEqual(TaskAlerts.dueText(due, hasTime: false, seen: at(2026, 12, 25, 9)), "Due today")
        XCTAssertTrue(TaskAlerts.dueText(due, hasTime: true, seen: at(2026, 12, 24, 15)).hasPrefix("Due tomorrow at "))
        XCTAssertFalse(TaskAlerts.dueText(due, hasTime: true, seen: at(2026, 12, 25, 14)).contains("tomorrow"))
        XCTAssertTrue(TaskAlerts.dueText(due, hasTime: false, seen: at(2026, 12, 28, 9)).hasPrefix("Was due "))
    }

    func testDoseTakenEarlyIsNotAskedForAgainToday() {
        let morning = at(2026, 12, 25, 7)                       // a Friday
        XCTAssertEqual(DailyReminder.slots(minute: 480, doneToday: false, now: morning).count, 1)
        let early = DailyReminder.slots(minute: 480, doneToday: true, now: morning)
        XCTAssertEqual(early.count, 7)                          // six other weekdays, plus next Friday once
        XCTAssertFalse(early.contains { $0.repeats && $0.comps.weekday == 6 })
        XCTAssertEqual(early.last?.comps.month, 1)
        XCTAssertEqual(early.last?.comps.day, 1)
        XCTAssertEqual(DailyReminder.slots(minute: 480, doneToday: true, now: at(2026, 12, 25, 9)).count, 1)   // already rung
    }

    func testOvernightBlockCoversTheNextMorning() {
        let friday: Set<Int> = [6]
        XCTAssertTrue(BlockWindow.covers(start: 1320, end: 360, weekdays: friday, weekday: 6, minute: 1380))
        XCTAssertTrue(BlockWindow.covers(start: 1320, end: 360, weekdays: friday, weekday: 7, minute: 300))
        XCTAssertFalse(BlockWindow.covers(start: 1320, end: 360, weekdays: friday, weekday: 6, minute: 300))
        XCTAssertTrue(BlockWindow.covers(start: 1320, end: 360, weekdays: [7], weekday: 1, minute: 0))
        XCTAssertTrue(BlockWindow.covers(start: 540, end: 600, weekdays: friday, weekday: 6, minute: 599))
        XCTAssertFalse(BlockWindow.covers(start: 540, end: 600, weekdays: friday, weekday: 6, minute: 600))
        XCTAssertEqual(BlockWindow.length(start: 1320, end: 360), 480)
    }

    func testSearchIsReadOnceAndStillMatches() {
        let q = SmartQueryParser.current("Café budget")
        XCTAssertEqual(q.foldedWords.count, q.words.count)
        XCTAssertTrue(q.matches("The cafe's budget"))
        XCTAssertFalse(q.matches("The cafe"))
    }

    // Water on two devices.
    func testDrinksFromTwoDevicesSettle() throws {
        let now = Date()
        func pack(_ d: [Drink]) throws -> Data { try JSONEncoder().encode(d) }
        let a = Drink(kind: "water", at: now.addingTimeInterval(-600), caffeine: 0, water: 250)
        let b = Drink(kind: "water", at: now.addingTimeInterval(-60), caffeine: 0, water: 500)
        let phone = try pack([a]), pad = try pack([b])
        let both = try XCTUnwrap(Drinks.merge(mine: phone, theirs: pad, gone: [], now: now))
        XCTAssertEqual(try JSONDecoder().decode([Drink].self, from: both).map(\.water), [250, 500])
        XCTAssertEqual(Drinks.merge(mine: pad, theirs: phone, gone: [], now: now), both)      // the same on either side
        XCTAssertEqual(Drinks.merge(mine: pad, theirs: both, gone: [], now: now), both)       // takes it as it is
        XCTAssertEqual(Drinks.merge(mine: both, theirs: pad, gone: [], now: now), both)       // an older copy changes nothing
        let undone = try XCTUnwrap(Drinks.merge(mine: both, theirs: pad, gone: [a.id.uuidString], now: now))
        XCTAssertEqual(try JSONDecoder().decode([Drink].self, from: undone), [b])
        XCTAssertEqual(Drinks.merge(mine: phone, theirs: Data("?".utf8), gone: [], now: now), phone)
    }

    func testUndoneDrinksStayUndoneOnBothDevices() {
        XCTAssertEqual(Drinks.mergeRemoved(mine: ["a"], theirs: ["b"]), ["b", "a"])
        XCTAssertEqual(Drinks.mergeRemoved(mine: ["a", "b"], theirs: ["b", "a"]), ["b", "a"])
        XCTAssertEqual(Drinks.mergeRemoved(mine: [], theirs: ["b"]), ["b"])
    }

    // Lists changed on two devices.
    private struct SyncRow: Codable, Equatable { var id = UUID(); var name: String; var at = Date(); var amount = 72.35 }

    func testListsFromTwoDevicesAreCombined() throws {
        func pack(_ r: [SyncRow]) throws -> Data { try JSONEncoder().encode(r) }
        func names(_ v: Any?) throws -> [String] { try JSONDecoder().decode([SyncRow].self, from: try XCTUnwrap(v as? Data)).map(\.name) }
        let a = SyncRow(name: "a"), b = SyncRow(name: "b"), x = SyncRow(name: "x"), y = SyncRow(name: "y")
        let base = try pack([a, b])
        let both = SyncMerge.merge(mine: try pack([a, b, x]), theirs: try pack([a, b, y]), last: base, dead: { _ in false })
        XCTAssertEqual(Set(try names(both)), ["a", "b", "x", "y"])
        // Deleted here stays deleted.
        XCTAssertEqual(SyncMerge.changes(last: base, mine: try pack([a])).gone, [b.id.uuidString])
        let left = SyncMerge.merge(mine: try pack([a]), theirs: base, last: base, dead: { $0 == b.id.uuidString })
        XCTAssertEqual(try names(left), ["a"])
        // A settings struct isn't a list: it travels whole.
        XCTAssertNil(SyncMerge.merge(mine: Data("{\"sleep\":1}".utf8), theirs: Data("{\"sleep\":2}".utf8), last: nil, dead: { _ in false }))
    }

    // Email addresses.
    func testAddressLinesSplitOutsideQuotes() {
        XCTAssertEqual(MailAddresses.split("\"Lee, Sam\" <sam@example.com>, jo@example.com; a@example.com"),
                       ["\"Lee, Sam\" <sam@example.com>", "jo@example.com", "a@example.com"])
        XCTAssertEqual(MailAddresses.split("Bob \" x, y@example.com"), ["Bob \" x", "y@example.com"])
        XCTAssertEqual(parseFrom("a > b <sam@example.com>").1, "sam@example.com")        // this crashed
    }

    func testOnlyAWholeStopEndsTalk() {
        XCTAssertTrue(VoiceLoop.endsTalk("Stop."))
        XCTAssertFalse(VoiceLoop.endsTalk("find the bus stop"))
        XCTAssertFalse(VoiceLoop.endsTalk("remind me to say bye"))
    }

    // The three designs.
    func testFreeTimeIsWhatIsLeftBetweenThings() {
        let busy = [DaySpan(id: "a", start: 600, end: 630), DaySpan(id: "b", start: 620, end: 660), DaySpan(id: "c", start: 720, end: 780)]
        let free = DayMath.gaps(busy, from: 570, to: 840)
        XCTAssertEqual(free.map(\.start), [570, 660, 780])
        XCTAssertEqual(free.map(\.end), [600, 720, 840])
    }

    func testPausingAFocusKeepsTheTimeLeft() {
        let start = Date(timeIntervalSince1970: 1_000)
        let paused = start.addingTimeInterval(300)
        let back = DayMath.resumedStart(start, pausedAt: paused, now: paused.addingTimeInterval(900))
        XCTAssertEqual(back, start.addingTimeInterval(900))
    }

    @MainActor func testClearDayIsTheDefaultAndEveryEarlierLayoutIsStillThere() {
        XCTAssertEqual(TodayLayout.standard, .clearDay)
        XCTAssertEqual(TasksLayout.standard, .clearDay)
        XCTAssertEqual(InboxLayout.standard, .allMail)          // one list, every account
        for d in KeelDesign.allCases {
            XCTAssertEqual(TodayLayout(rawValue: d.rawValue)?.design, d)
            XCTAssertEqual(TasksLayout(rawValue: d.rawValue)?.design, d)
            XCTAssertEqual(InboxLayout(rawValue: d.rawValue)?.design, d)
            XCTAssertEqual(FocusFace(rawValue: d.rawValue)?.design, d)
        }
        XCTAssertEqual(TodayLayout.allCases.count, 14)
        XCTAssertEqual(TasksLayout.allCases.count, 14)
        XCTAssertEqual(InboxLayout.allCases.count, 15)
    }

    @MainActor func testOnlyRealSignInProblemsAskYouToSignIn() {
        let now = Date()
        XCTAssertEqual(MailAccountHealth.kind(MailHTTPError(status: 401), lastSynced: now), .signedOut)
        XCTAssertEqual(MailAccountHealth.kind(MailNetError.auth, lastSynced: now), .signedOut)
        XCTAssertNil(MailAccountHealth.kind(URLError(.notConnectedToInternet), lastSynced: nil))
        XCTAssertNil(MailAccountHealth.kind(MailHTTPError(status: 503), lastSynced: now.addingTimeInterval(-600), now: now))
        XCTAssertEqual(MailAccountHealth.kind(MailHTTPError(status: 503), lastSynced: now.addingTimeInterval(-90_000), now: now), .failing)
        XCTAssertEqual(OAuthManager.tokenStatus(400, Data(#"{"error":"invalid_grant"}"#.utf8)), 401)
        XCTAssertEqual(OAuthManager.tokenStatus(500, Data()), 500)
    }

    @MainActor func testEveryoneMovesToAllMailOnceAndCanPickSomethingElse() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "allmail-test")); defer { d.removePersistentDomain(forName: "allmail-test") }
        d.set("clearDay", forKey: InboxDesign.layoutKey)
        var sent: [String: String] = [:]
        InboxLayout.moveToAllMail(d) { sent[$0] = $1 }
        XCTAssertEqual(d.string(forKey: InboxDesign.layoutKey), "allMail")
        XCTAssertEqual(sent["s:" + InboxDesign.layoutKey], "allMail", "iCloud would bring the old layout back")
        XCTAssertFalse(SettingsSync.syncs(InboxLayout.movedKey), "each device moves on its own")
        d.set("clearDay", forKey: InboxDesign.layoutKey)
        InboxLayout.moveToAllMail(d) { _, _ in XCTFail("moved twice") }
        XCTAssertEqual(d.string(forKey: InboxDesign.layoutKey), "clearDay")
    }

    func testAnEditedPageComesBackTheSame() {
        var p = PagePrefs()
        p.blocks = [BlockPrefs("now"), BlockPrefs("timeline")]
        p.columns = 2
        XCTAssertEqual(PagePrefs.decode(p.encoded), p)
        XCTAssertEqual(PagePrefs.decode("not saved right"), PagePrefs())
    }

    // Claude deleting tasks: the exact one, or nothing.
    @MainActor func testClaudeOnlyDeletesTheExactTask() {
        let asked = [(title: "Mop floors", list: "Household")]
        XCTAssertTrue(ClaudeBridge.isMatch(title: "Mop floors", list: "Household", asked: asked))
        XCTAssertFalse(ClaudeBridge.isMatch(title: "Mop floors and stairs", list: "Household", asked: asked))
        XCTAssertFalse(ClaudeBridge.isMatch(title: "Mop floors", list: "Bathroom", asked: asked))
        XCTAssertFalse(ClaudeBridge.isMatch(title: "Mop floors", list: "Household", asked: []))
    }

    @MainActor func testADeletedRoutineCanBePutBack() {
        let d = UserDefaults.standard
        let old = d.data(forKey: RoutineStore.key), oldTrash = d.data(forKey: RoutineTrash.key)
        defer { d.set(old, forKey: RoutineStore.key); d.set(oldTrash, forKey: RoutineTrash.key); RoutineProgress.shared.reload() }
        let r = Routine(name: "Test evening", icon: "moon", steps: [.init(title: "Tidy up", minutes: 10)])
        RoutineStore.all = [r]
        RoutineStore.all = []
        XCTAssertEqual(RoutineTrash.all.filter { $0.routine.id == r.id }.count, 1)
        RoutineTrash.restore(r)
        XCTAssertEqual(RoutineStore.all, [r])
        XCTAssertFalse(RoutineTrash.all.contains { $0.routine.id == r.id })
    }

    // The server can hand over the same request twice: it's done once, and a real second one still is.
    func testClaudeRequestsAreDoneOnce() {
        let a: [String: Any] = ["type": "log_drink", "args": ["ounces": 8], "at": "2026-01-05T10:00:00.000Z"]
        let b: [String: Any] = ["type": "log_drink", "args": ["ounces": 8], "at": "2026-01-05T10:05:00.000Z"]
        let first = ClaudeBridge.unseen([a], done: [])
        XCTAssertEqual(first.todo.count, 1)
        let second = ClaudeBridge.unseen([a, b], done: first.done)
        XCTAssertEqual(second.todo.count, 1)
        XCTAssertEqual(second.todo.first?["at"] as? String, "2026-01-05T10:05:00.000Z")
        XCTAssertEqual(ClaudeBridge.unseen([a, b], done: second.done).todo.count, 0)
    }

    // Tasks → ⋯ → Delete from a list: whole titles only, and a title in two lists is left for you to choose.
    func testDeletingFromAPastedList() {
        let open = [CleanupText.Open(title: "Mop floors", list: "Household"), .init(title: "Empty trash", list: "Household"),
                    .init(title: "Empty trash", list: "Bathroom"), .init(title: "Check Sam’s bag", list: "Weekly"), .init(title: "Tips: read", list: "Weekly")]
        XCTAssertEqual(CleanupText.find("- [ ] mop  floors\nMop\nEmpty trash", in: open), .init(sure: [0], check: [1, 2], missing: ["Mop"]))
        XCTAssertEqual(CleanupText.find("Empty trash [Bathroom]\nCheck Sam's bag\nTips: read", in: open), .init(sure: [2, 3, 4]))
        XCTAssertEqual(CleanupText.find("Household:\n1. Empty trash\n\nEverything in Weekly.\nEverything in Garden", in: open),
                       .init(sure: [1, 3, 4], missing: ["Everything in Garden"]))
    }

    // MARK: Cards anywhere

    func testArrangingAPage() {
        let known: (String) -> Bool = { $0 != "gone" }
        XCTAssertEqual(Arrange.decode("", defaults: ["a", "b"], known: known), ["a", "b"])
        XCTAssertEqual(Arrange.decode("v2,b,gone,a,b", defaults: ["x"], known: known), ["b", "a"])
        // A page you emptied stays empty; it doesn't go back to how it started.
        XCTAssertEqual(Arrange.decode(Arrange.encode([]), defaults: ["a"], known: known), [])
        XCTAssertTrue(Arrange.byHand("v2")); XCTAssertTrue(Arrange.byHand("v2,a")); XCTAssertFalse(Arrange.byHand("next,plan"))
        XCTAssertEqual(Arrange.moved(["a", "b", "c"], "c", by: -1), ["a", "c", "b"])
        XCTAssertEqual(Arrange.moved(["a", "b"], "a", by: -1), ["a", "b"])
        XCTAssertEqual(Arrange.dropped(["a", "b", "c"], "a", on: "c"), ["b", "c", "a"])
        XCTAssertEqual(Arrange.dropped(["a", "b", "c"], "c", on: "a"), ["c", "a", "b"])
        XCTAssertEqual(Arrange.inserted(["a", "b"], ["n", "b", "m"], at: 1), ["a", "n", "m", "b"])
        XCTAssertEqual(Arrange.split(["hero", "cards", "a"], "cards", into: ["x", "a", "y"]), ["hero", "x", "y", "a"])
        XCTAssertEqual(Arrange.pairs(["A", "b", "c", "d", "E"]) { $0 == $0.lowercased() }.map(\.ids), [["A"], ["b", "c"], ["d"], ["E"]])
        XCTAssertEqual(Arrange.grids(["a", "b", "W", "c"]) { $0 == "W" }.map(\.ids), [["a", "b"], ["W"], ["c"]])
    }

    @MainActor func testEveryCardCanGoOnAPage() {
        let items = PageCard.groups.flatMap(\.items)
        XCTAssertEqual(Set(items.map(\.id)).count, items.count, "a card is listed twice")
        for i in items { XCTAssertTrue(PageCard(i.id).exists, i.id) }
        for m in HomeModule.allCases { XCTAssertTrue(items.contains { $0.id == PageCard(m).id }, m.rawValue) }
        XCTAssertFalse(PageCard("card:nothing").exists)
        XCTAssertFalse(PageCard("tool:nothing").exists)
    }

    func testBodyPageKeepsWhatYouPut() {
        let page = [BodyItem(.quickLog), BodyItem(id: "metric:" + BodyMetric.hrv.rawValue), BodyItem(.week)]
        XCTAssertEqual(BodyItem.current(BodyItem.encode(page)).map(\.id), page.map(\.id))
        XCTAssertTrue(BodyItem.current("-").isEmpty)
        XCTAssertEqual(BodyItem.current("quickLog,notACard,quickLog").map(\.id), ["quickLog"])
    }

    // MARK: Gyms and equipment

    @MainActor func testEveryExerciseHasItsEquipment() {
        for ex in ExerciseLibrary.all { XCTAssertNotNil(EquipmentDatabase.needs(ex.name), ex.name) }
    }

    @MainActor func testAWorkoutOnlyUsesWhatYouHave() {
        for gear in [Set<Gear>(), GymKind.hotel.gear] {
            let plan = WorkoutBuilder.build(tide: 80, goal: .muscle, kit: .gym, fatigue: [:], weekSets: [:], gear: gear)
            XCTAssertFalse(plan.session.exercises.isEmpty)
            for e in plan.session.exercises {
                let ex = ExerciseLibrary.exercise(e.exerciseId)!
                XCTAssertTrue((EquipmentDatabase.needs(ex.name) ?? []).isSubset(of: gear), ex.name)
            }
        }
    }

    func testGymsFromTheTwoMapsAreJoined() {
        let json = """
        {"elements":[
          {"type":"node","id":1,"lat":40.0001,"lon":-75.0001,"tags":{"name":"Harbor Gym","leisure":"fitness_centre"}},
          {"type":"node","id":2,"lat":40.02,"lon":-75.02,"tags":{"name":"Iron Room","leisure":"fitness_centre","sport":"powerlifting"}}
        ]}
        """
        let osm = OpenStreetMap.parse(Data(json.utf8))
        XCTAssertEqual(osm.count, 2)
        let apple = [GymPlace(id: "a", name: "Harbor Gym & Spa", address: "1 Main St", latitude: 40, longitude: -75, website: nil, osm: nil)]
        let all = GymPlace.merged(apple, osm, from: (40, -75))
        XCTAssertEqual(all.map(\.name), ["Harbor Gym & Spa", "Iron Room"])
        XCTAssertNotNil(all[0].osm)
        XCTAssertEqual(all[1].osm?.kind, .strength)
    }

    func testTheSameGymHasTheSameKeyOnEveryPhone() {
        XCTAssertEqual(GymShare.key(name: "Harbor Gym", latitude: 40.00012, longitude: -75.00021), GymShare.key(name: "harbor  gym", latitude: 39.99992, longitude: -74.99984))
        XCTAssertNotEqual(GymShare.key(name: "Harbor Gym", latitude: 40, longitude: -75), GymShare.key(name: "Harbor Gym", latitude: 40.1, longitude: -75))
        XCTAssertEqual(GymShare.answer(["gear": [Gear.allCases[0].rawValue, "teleporter"], "lists": 3])?.gear, [Gear.allCases[0]])
        XCTAssertNil(GymShare.answer(["error": "no"]))
    }

    func testSwapsWorkTheSameMuscle() {
        XCTAssertEqual(WorkoutEdit.swapScore(primary: ["back"], secondary: ["chest"], of: ["chest"], []), 0)
        XCTAssertGreaterThan(WorkoutEdit.swapScore(primary: ["chest"], secondary: ["triceps"], of: ["chest"], ["triceps"]),
                             WorkoutEdit.swapScore(primary: ["shoulders", "chest"], secondary: [], of: ["chest"], ["triceps"]))
    }

    // MARK: Calendar designs

    func testHowFullADayIs() {
        let d = [DaySpan(id: "a", start: 540, end: 600), DaySpan(id: "b", start: 570, end: 660), DaySpan(id: "c", start: 1300, end: 1400)]
        XCTAssertEqual(ChartMath.busy(d, from: 480, to: 1260), 120)
        XCTAssertEqual([0, 0.1, 0.3, 0.5, 0.9].map(ChartMath.level), [0, 1, 2, 3, 4])
        let w = ChartMath.window(from: 480, to: 1260, spans: [DaySpan(id: "early", start: 375, end: 400), DaySpan(id: "late", start: 1300, end: 1439)])
        XCTAssertEqual(w.from, 360); XCTAssertEqual(w.to, 1440)
    }

    func testOverlappingThingsSitSideBySide() {
        let l = ChartMath.lanes([DaySpan(id: "a", start: 540, end: 660), DaySpan(id: "b", start: 600, end: 630), DaySpan(id: "c", start: 630, end: 700), DaySpan(id: "d", start: 700, end: 720)])
        XCTAssertEqual(l["a"], ChartMath.Lane(lane: 0, of: 2)); XCTAssertEqual(l["b"], ChartMath.Lane(lane: 1, of: 2))
        XCTAssertEqual(l["c"], ChartMath.Lane(lane: 1, of: 2)); XCTAssertEqual(l["d"], ChartMath.Lane(lane: 0, of: 1))
    }

    func testWhereADropLands() {
        XCTAssertEqual(ChartMath.minute(atY: 101, height: 780, from: 480, to: 1260), 585)
        XCTAssertEqual(ChartMath.minute(atY: 9_999, height: 780, from: 480, to: 1260), 1245)
        XCTAssertEqual(ChartMath.minute(onRingX: 200, y: 5, size: 400, width: 40), 720)       // the top is noon
        XCTAssertEqual(ChartMath.minute(onRingX: 5, y: 200, size: 400, width: 40), 360)       // the left is 6 in the morning
        XCTAssertNil(ChartMath.minute(onRingX: 200, y: 200, size: 400, width: 40))
    }

    func testFillingFreeTime() {
        let day = [DaySpan(id: "g", start: 600, end: 690), DaySpan(id: "h", start: 800, end: 830)]
        XCTAssertEqual(ChartMath.fill([45, 30, 60, 30], into: [day], perDay: 9),
                       [.init(task: 0, day: 0, start: 600), .init(task: 1, day: 0, start: 655), .init(task: 3, day: 0, start: 800)])
        // Over several days: one each before a second.
        XCTAssertEqual(ChartMath.fill([30, 30, 30], into: [day, day], perDay: 1).map(\.day), [0, 1])
    }

    func testEachLayoutRemembersItsView() {
        let raw = ChartMath.setting(ChartMath.setting("", layout: "clearday", to: "week"), layout: "timeleft", to: "day")
        XCTAssertEqual(ChartMath.span(raw, layout: "clearday"), "week")
        XCTAssertEqual(ChartMath.span(ChartMath.setting(raw, layout: "clearday", to: "month"), layout: "clearday"), "month")
        XCTAssertNil(ChartMath.span(raw, layout: "dayring"))
    }

    func testTheCalendarInWords() {
        let clock: (Int) -> String = { "\($0 / 60):" + String(format: "%02d", $0 % 60) }
        let sync = ChartWords.Thing(title: "Team sync", start: 660, end: 690), dentist = ChartWords.Thing(title: "Dentist", start: 840, end: 900)
        XCTAssertEqual(ChartWords.plain(ChartWords.today([sync, dentist], now: 620, clock: clock)), "Team sync in 40 minutes, then nothing until Dentist at 14:00.")
        XCTAssertEqual(ChartWords.plain(ChartWords.today([sync, dentist], now: 670, clock: clock)), "Team sync until 11:30, then nothing until Dentist at 14:00.")
        XCTAssertEqual(ChartWords.plain(ChartWords.today([sync, dentist], now: 700, clock: clock)), "Nothing until Dentist at 14:00, then nothing else today.")
        XCTAssertEqual(ChartWords.plain(ChartWords.today([sync], now: 1000, clock: clock)), "That’s everything for today.")
        XCTAssertEqual(ChartWords.plain(ChartWords.day([sync, dentist], gaps: [DaySpan(id: "g", start: 900, end: 1260)], clock: clock)),
                       "Team sync at 11:00 and Dentist at 14:00. 6 h free from 15:00.")
        XCTAssertEqual(ChartWords.plain(ChartWords.day([], gaps: [], clock: clock)), "Nothing planned.")
        XCTAssertEqual(ChartWords.today([sync], now: 620, clock: clock).first?.item, 0)
        XCTAssertEqual(ChartMath.icon("Lunch with Sam"), "fork.knife"); XCTAssertNil(ChartMath.icon("Recall notice"))
    }

    @MainActor func testTheCalendarHasSixDesignsAndKeepsItsOriginal() {
        XCTAssertEqual(CalendarLayout.designed.count, 6)
        XCTAssertEqual(CalendarLayout.allCases.count, 7)
        XCTAssertEqual(CalendarLayout.standard, .clearDay)
        for d in KeelDesign.allCases { XCTAssertNotNil(CalendarLayout(rawValue: d.rawValue)) }
        XCTAssertTrue(KeelDesign.pageKeys.contains(ScreenDesign.calendar.layoutKey))
        var p = ChartPrefs()
        XCTAssertEqual(p.start, 480); XCTAssertEqual(p.end, 1260)
        p.color = "teal"; p.hideFree = true
        XCTAssertEqual(ChartPrefs.decode(p.encoded), p)
        XCTAssertEqual(ChartPrefs.decode("not saved right"), ChartPrefs())
    }

    @MainActor func testADayKnowsItsFreeTimeAndItsTasks() {
        let cal = Calendar.current
        let day = cal.date(byAdding: .day, value: 3, to: cal.startOfDay(for: Date()))!
        let timed = TaskItem(title: "Write the talk"), loose = TaskItem(title: "Call the bank")
        timed.dueDate = ChartDay.date(day, 600); timed.estimatedMinutes = 60
        loose.dueDate = day
        let d = ChartDay.build([day], events: [], tasks: [timed, loose], prefs: ChartPrefs(), now: Date())[0]
        XCTAssertEqual(d.items.map(\.start), [600])
        XCTAssertEqual(d.anytime.map(\.title), ["Call the bank"])
        XCTAssertEqual(d.gaps.first, DaySpan(id: "gap:480", start: 480, end: 600))
        XCTAssertFalse(d.past)
    }

    // MARK: Water and Body on Apple Watch

    func testWatchDrinksNeverCountTwice() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let tap = WatchWater.Row(kind: "water", at: now, ml: 300, caffeine: 0)
        var phone = WatchWater.blank(now: now, ounces: false)
        phone.drinks = [.init(kind: "coffee", at: now, ml: 200, caffeine: 95)]
        phone.otherML = 100
        phone.week = [0, 500, 200]
        var taps = WatchTaps(added: [tap])
        XCTAssertEqual(phone.with(taps, now: now).total, 600)
        XCTAssertEqual(phone.with(taps, now: now).week, [0, 500, 500])
        phone.drinks.append(tap)                                    // it reached the iPhone
        XCTAssertEqual(phone.with(taps, now: now).total, 600)
        taps.settle(with: phone, now: now)
        XCTAssertTrue(taps.added.isEmpty)
        taps.removed = [tap.id]                                     // undone on the Watch before the iPhone hears
        XCTAssertEqual(phone.with(taps, now: now).total, 300)
    }

    func testWatchWaterStartsAgainAfterMidnight() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        var w = WatchWater.blank(now: now, ounces: true)
        w.drinks = [.init(kind: "water", at: now, ml: 500, caffeine: 0)]
        w.goal = 2_500; w.week = [100, 200, 500]
        let next = w.with(WatchTaps(), now: now.addingTimeInterval(86_400))
        XCTAssertEqual(next.total, 0); XCTAssertEqual(next.goal, 2_000); XCTAssertEqual(next.week, [200, 500, 0])
        XCTAssertEqual(w.text(500), "17 oz")
    }

    func testWatchPayloadFromAnOlderPhoneStillOpens() {
        let old = Data(#"{"tasks":[],"habits":[],"events":[],"updatedAt":"2026-01-01T00:00:00Z"}"#.utf8)
        XCTAssertNotNil(WatchCoding.decode(WatchPayload.self, old))
        XCTAssertNil(WatchCoding.decode(WatchPayload.self, old)?.water)
        let drink = WatchAction.logDrink(.init(kind: "tea", at: Date(), ml: 240, caffeine: 45))
        XCTAssertNotNil(WatchCoding.encode(drink).flatMap { WatchCoding.decode(WatchAction.self, $0) })
    }

    // MARK: Strength sets and Smart Stack cards on Apple Watch

    private func lift() -> WatchLift {
        WatchLift(name: "Push", moves: [
            .init(exercise: "bench-press", name: "Bench press", sets: [.init(reps: 5, weight: 95, warmup: true), .init(reps: 8, weight: 135), .init(reps: 8, weight: 135)]),
            .init(exercise: "plank", name: "Plank", measure: "sec", weighted: false, sets: [.init(reps: 30, weight: 0)]),
        ])
    }

    func testTickingASetCarriesItsWeightForward() {
        var l = lift()
        XCTAssertEqual(l.next(), .init(move: 0, set: 0))
        var warm = l.moves[0].sets[0]; warm.done = true
        l.apply(.init(lift: l.id, move: l.moves[0].id, row: warm))
        XCTAssertEqual(l.moves[0].sets[1].weight, 135, "a warm-up doesn't change the working sets")
        var row = l.moves[0].sets[1]; row.weight = 140; row.reps = 6; row.done = true
        l.apply(.init(lift: l.id, move: l.moves[0].id, row: row))
        XCTAssertEqual(l.moves[0].sets[2].weight, 140); XCTAssertEqual(l.moves[0].sets[2].reps, 6)
        XCTAssertEqual(l.next(), .init(move: 0, set: 2))
        XCTAssertEqual(l.next(from: 1), .init(move: 1, set: 0))
        XCTAssertEqual(l.volume, 840); XCTAssertEqual(l.done, 2); XCTAssertEqual(l.total, 4)
        XCTAssertEqual(l.text(l.moves[1].sets[0], in: l.moves[1]), "30 sec")
        l.apply(.init(lift: UUID(), move: l.moves[0].id, row: .init(reps: 1, weight: 1)))
        XCTAssertEqual(l.total, 4, "a tap for another workout changes nothing")
    }

    func testWatchTapsCountOnceTheIPhoneHasThem() {
        let l = lift()
        var row = l.moves[0].sets[1]; row.done = true
        let e = WatchLift.Edit(lift: l.id, move: l.moves[0].id, row: row)
        let extra = WatchLift.Edit(lift: l.id, move: l.moves[0].id, row: .init(reps: 8, weight: 135))
        XCTAssertEqual(l.with([e, extra], applied: []).done, 1)
        XCTAssertEqual(l.with([e, extra], applied: []).total, 5)
        XCTAssertEqual(l.with([e, extra], applied: [extra.id]).total, 4)
        let again = l.with([e], applied: []).fresh()
        XCTAssertNotEqual(again.id, l.id); XCTAssertEqual(again.done, 0)
        let sent = WatchCoding.encode(WatchAction.finishLift(l, true)).flatMap { WatchCoding.decode(WatchAction.self, $0) }
        if case .finishLift(let back, let saved)? = sent { XCTAssertEqual(back.moves, l.moves); XCTAssertTrue(saved) } else { XCTFail("didn't come back") }
    }

    @MainActor func testAWorkoutFromTheWatchIsSavedOnce() {
        let old = UserDefaults.standard.data(forKey: WorkoutDraft.key), history = StrengthStore.sessions
        defer { UserDefaults.standard.set(old, forKey: WorkoutDraft.key); StrengthStore.sessions = history }
        StrengthStore.sessions = []
        let open = StrengthSession(name: "Legs", exercises: [LoggedExercise(exerciseId: "back-squat", sets: [LiftSet(reps: 5, weight: 100), LiftSet(reps: 5, weight: 100)])])
        WorkoutDraft.save(open)
        let l = LiftLink.lift(from: open)
        var row = l.moves[0].sets[0]; row.done = true; row.weight = 110
        let tap = WatchLift.Edit(lift: l.id, move: l.moves[0].id, row: row)
        LiftLink.receive(tap); LiftLink.receive(tap)
        XCTAssertEqual(WorkoutDraft.current?.exercises[0].sets.map(\.weight), [110, 110])
        XCTAssertEqual(WorkoutDraft.current?.setCount, 1)
        // Another workout done on the Watch alone leaves the open one open.
        var alone = lift(); alone.moves[0].sets[1].done = true; alone.end = Date()
        LiftLink.finish(alone, recorded: true); LiftLink.finish(alone, recorded: true)
        XCTAssertEqual(StrengthStore.sessions.map(\.id), [alone.id])
        XCTAssertNotNil(WorkoutDraft.current)
        LiftLink.finish(l.with([tap], applied: []), recorded: true)
        XCTAssertNil(WorkoutDraft.current)
        XCTAssertEqual(StrengthStore.sessions.count, 2)
    }

    func testSmartStackCardsShowWhenTheyMatter() {
        let cal = Calendar.current
        let now = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        func at(_ h: Int, _ m: Int = 0) -> Date { cal.date(bySettingHour: h, minute: m, second: 0, of: now)! }
        var p = WatchPayload()
        p.updatedAt = now
        p.events = [.init(title: "Old", start: at(9), end: at(10)), .init(title: "Lunch", start: at(13), end: at(14))]
        XCTAssertEqual(WatchCards.windows("KeelWatchNextEvent", p, now: now), [.init(from: at(12, 30), to: at(13, 10), important: true)])
        p.meds = [.init(id: UUID(), name: "A", slot: 11 * 60, takenAt: at(11)), .init(id: UUID(), name: "B", slot: 11 * 60 + 30, takenAt: nil), .init(id: UUID(), name: "C", slot: 20 * 60, takenAt: nil)]
        XCTAssertEqual(WatchCards.windows("KeelWatchMeds", p, now: now).map(\.from), [at(11, 20), at(19, 50)])
        XCTAssertEqual(WatchCards.nextMed(p, now: now)?.name, "B")
        XCTAssertEqual(WatchCards.nextMed(p, now: at(16))?.name, "C", "a dose missed hours ago gives way to the next one")
        var w = WatchWater.blank(now: now, ounces: false); w.goal = 2_000
        w.drinks = [.init(kind: "water", at: at(9), ml: 1_100, caffeine: 0)]
        XCTAssertEqual(WatchCards.windows("KeelWatchWater", p, water: w, now: now).map(\.from), [at(19)], "on track until the evening")
        XCTAssertTrue(WatchCards.windows("KeelWatchStrength", p, now: now).isEmpty)
        p.routines = [Routine(name: "Morning", icon: "sun.max", steps: [], startAt: 7 * 60), Routine(name: "Evening", icon: "moon", steps: [], startAt: 20 * 60)]
        XCTAssertEqual(WatchCards.nextRoutine(p, now: now)?.name, "Evening")
        XCTAssertEqual(WatchCards.nextRoutine(p, now: at(7, 20))?.name, "Morning")
    }

    func testVitalsComparedWithYourUsual() {
        XCTAssertNil(WatchBody.flag(60, among: [60, 61]))
        XCTAssertEqual(WatchBody.flag(75, among: [58, 60, 62, 60, 60])?.flag, 1)
        XCTAssertEqual(WatchBody.flag(45, among: [58, 60, 62, 60, 60])?.flag, -1)
        XCTAssertEqual(WatchBody.flag(60, among: [58, 60, 62, 60, 60])?.flag, 0)
    }

    // MARK: Body pages and the Water screen

    @MainActor func testLookCloserIsAddedOnceUnderTheScores() {
        XCTAssertEqual(BodyItem.offering("quickLog,dials,week"), "quickLog,dials,pages,week")
        XCTAssertEqual(BodyItem.offering("week"), "pages,week")
        XCTAssertNil(BodyItem.offering("dials,pages"))
        XCTAssertNil(BodyItem.offering("-")); XCTAssertNil(BodyItem.offering(""))
    }

    func testRowsSwitchOffAndOn() {
        let off = BodyRows.setting("Sleep", on: false, BodyRows.setting("Water", on: false, ""))
        XCTAssertEqual(off, "Water,Sleep")
        XCTAssertFalse(BodyRows.shows("Sleep", off)); XCTAssertTrue(BodyRows.shows("Stress", off))
        XCTAssertEqual(BodyRows.setting("Water", on: true, off), "Sleep")
        XCTAssertEqual(BodyBar.week([1, 2, 3], ending: Date(timeIntervalSince1970: 1_790_000_000)).last?.id, Date(timeIntervalSince1970: 1_790_000_000))
    }
}
