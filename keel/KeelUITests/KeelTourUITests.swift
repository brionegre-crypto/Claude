import XCTest

/// Walks every main screen of Keel with made-up data (the app's debug-only `-KeelDemo` mode: no sign-ins, no sync).
/// Used for screenshots and for profiling tab switches and scrolling with Instruments:
///
///     xcodebuild test -scheme KeelTour -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
///
/// Set TEST_RUNNER_KEEL_SYNC_DIR to a folder and the tour pauses at each screen, writing `<name>.ready` and
/// waiting for `<name>.done`, so a script outside can take a `simctl io screenshot` of exactly that screen.
final class KeelTourUITests: XCTestCase {
    private var app: XCUIApplication!
    private let syncDir = ProcessInfo.processInfo.environment["KEEL_SYNC_DIR"]
    private let laps = Int(ProcessInfo.processInfo.environment["KEEL_TOUR_LAPS"] ?? "") ?? 1

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-KeelDemo", "YES", "-KeelDemoReset", "YES"]     // fresh demo data for every test
        // KEEL_ATTACH=1: Keel was already launched (by Instruments, with -KeelDemo YES); drive that copy.
        if ProcessInfo.processInfo.environment["KEEL_ATTACH"] == "1" { app.activate() } else { app.launch() }
    }

    func testTourEveryScreen() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        checkpoint("home")

        // Settings → Customize Keel → Look & feel → Chart Table
        tap(app.buttons["Settings"])
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        checkpoint("settings")
        tap(find("Customize Keel"))
        tap(find("Look & feel"))
        let chart = find("Chart Table")
        checkpoint("customize-look")
        tap(chart)
        checkpoint("customize-chart-table")
        tap(app.navigationBars["Appearance"].buttons.element(boundBy: 0))         // back from Look & feel
        tap(app.navigationBars["Customize Keel"].buttons.element(boundBy: 0))     // back from Customize
        tap(app.navigationBars["Settings"].buttons["Done"])

        for lap in 0..<laps {
            let first = lap == 0
            visit("inbox", shot: first ? "inbox" : nil)
            visit("tasks", shot: first ? "tasks" : nil)
            visit("calendar", shot: nil)
            if first {
                tap(app.buttons.matching(NSPredicate(format: "label == 'Day'")).firstMatch)     // Calendar → Day
                checkpoint("calendar-day")
                scroll()
            }
            visit("notes", shot: first ? "notes" : nil)
            visit("today", shot: nil)
        }

        // The Log button in the middle of the floating bar: the one-line capture sheet.
        tap(barButton("log")); tap(app.buttons["Log something"])
        checkpoint("log")
        tap(app.navigationBars["Capture"].buttons["Cancel"])     // close the sheet
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.navigationBars["Capture"])
        wait(for: [gone], timeout: 10)
        let captainClose = app.navigationBars["Ask the Captain"].buttons["Close"]       // and the Captain behind it, if still open
        if captainClose.waitForExistence(timeout: 3) { captainClose.tap() }

        // Body: the Body card on Home opens the full Body screen.
        let body = find("Body")
        clearOfBar(body)
        tap(body)
        let opened = app.navigationBars.matching(NSPredicate(format: "identifier IN %@", ["Body", "Condition"])).firstMatch   // "Condition" in Chart Table
        XCTAssertTrue(opened.waitForExistence(timeout: 8), "Body didn't open")
        checkpoint("body")
        scroll()
    }

    /// For Instruments: switch between Inbox, Tasks and Calendar (week and day) and scroll each, three times over.
    func testProfileSwitchAndScroll() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        for _ in 0..<3 {
            for id in ["inbox", "tasks", "calendar"] {
                tap(tab(id))
                scroll()
                if id == "calendar" {
                    for mode in ["Week", "Day"] {
                        tap(app.buttons.matching(NSPredicate(format: "label == %@", mode)).firstMatch)
                        scroll()
                    }
                }
            }
        }
    }

    /// Routines from lists: a suggested Reminders list, picking any list, then the linked routine on the Voyage.
    func testRoutinesFromLists() {
        app.terminate(); app.launchArguments += ["-home.chart.style", "voyage"]; app.launch()   // these steps live on the Voyage route view
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        tap(tab("tasks"))
        tap(app.navigationBars.buttons["More"].firstMatch)                           // Tasks → More menu → Routines
        tap(find("Routines"))
        XCTAssertTrue(app.navigationBars["Routines"].waitForExistence(timeout: 8))
        XCTAssertTrue(find("Use “Bedtime” as a routine").waitForExistence(timeout: 5), "Bedtime list not suggested")
        checkpoint("rl1-suggested")
        tap(app.buttons.matching(NSPredicate(format: "label == 'Use'")).firstMatch)
        checkpoint("rl2-linked-editor")
        tap(app.buttons["Save"])
        closeFitOffer()
        checkpoint("rl3-routines")
        tap(find("Use a Reminders list as a routine"))
        checkpoint("rl4-list-picker")
        tap(find("Errands"))
        tap(app.buttons["Save"])
        closeFitOffer()
        XCTAssertTrue(find("Errands").waitForExistence(timeout: 5))
        checkpoint("rl5-routines-linked")

        // The Bedtime routine on the Voyage: tick a step, which completes that reminder.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap(tab("today"))
        let bedtime = find("Bedtime routine")
        clearOfBar(bedtime)
        tap(bedtime)
        checkpoint("rl6-voyage-bedtime")
        tap(app.buttons["Mark Take magnesium done"])
        checkpoint("rl7-ticked")
    }

    /// Loose tasks into routines: Keel's suggestions (approved), adding by hand, and the offer after linking a list.
    func testTasksFitRoutines() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        tap(tab("tasks"))
        tap(app.buttons["Schedule"])
        tap(find("Routines"))
        XCTAssertTrue(app.navigationBars["Routines"].waitForExistence(timeout: 8))
        let chip = app.buttons.matching(NSPredicate(format: "label ENDSWITH 'fit Morning'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 8), "no routine shows tasks that fit")
        checkpoint("fit1-chips")
        tap(chip)
        checkpoint("fit2-suggested")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add '")).firstMatch)
        checkpoint("fit3-added")

        // By hand: Evening wind-down → Edit → Add from your tasks → pick "Water the plants".
        // (Wait for the "Added … Undo" message to go, so it isn't what gets tapped.)
        let toast = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Added '")).firstMatch
        _ = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: toast)
        waitForExpectations(timeout: 8)
        tap(app.staticTexts["Evening wind-down"].firstMatch)          // the name, where a person taps
        tap(find("Add from your tasks"))
        // Pick it from the list (scrolling; typing into the sheet's search was unreliable late in long test runs).
        let plants = app.buttons.matching(NSPredicate(format: "label == 'Water the plants'")).firstMatch
        var n = 0
        while !(plants.exists && plants.isHittable) && n < 12 { app.swipeUp(velocity: .slow); n += 1 }
        tap(plants)
        checkpoint("fit4-manual-pick")
        // The bottom button stays reachable while searching.
        let addButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add ' AND label ENDSWITH 'to Evening wind-down'")).firstMatch
        if !addButton.waitForExistence(timeout: 8) {
            add(XCTAttachment(string: app.debugDescription))      // what was on screen, for the record
        }
        tap(addButton)
        checkpoint("fit5-manual-added")
        tap(app.buttons["Save"])

        // Link the Bedtime list: Keel offers the loose tasks that fit it as soon as the routine is saved.
        tap(app.buttons.matching(NSPredicate(format: "label == 'Use'")).firstMatch)
        tap(app.buttons["Save"])
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'Add to'")).firstMatch.waitForExistence(timeout: 8),
                      "no offer after linking Bedtime")
        checkpoint("fit6-offer-after-link")
    }

    /// Keel Voice: Settings (your work, your words), the mic in the Log sheet and the listening bar.
    func testKeelVoiceScreens() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        tap(app.buttons["Settings"])
        tap(find("Keel Voice"))
        XCTAssertTrue(app.navigationBars["Keel Voice"].waitForExistence(timeout: 5))
        let work = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'e.g.'")).firstMatch
        var n = 0
        while !(work.exists && work.isHittable) && n < 8 { app.swipeUp(velocity: .slow); n += 1 }      // below the keyboard setup
        tap(work); work.typeText("Pastor and men's ministry coach")
        checkpoint("kv1-settings")
        tap(app.navigationBars["Keel Voice"].buttons.element(boundBy: 0))
        tap(app.navigationBars["Settings"].buttons["Done"])

        tap(barButton("log")); tap(app.buttons["Log something"])
        let mic = app.descendants(matching: .any)["keelVoice.mic"].firstMatch
        XCTAssertTrue(mic.waitForExistence(timeout: 5), "no mic in the Log sheet")
        checkpoint("kv2-log-mic")
        mic.tap()
        checkpoint("kv3-listening")
    }

    /// The Keel keyboard end to end: add it in Settings (with Full Access), switch to it in a Keel text field, tap
    /// its mic, and check Keel's session starts and the keyboard sees it. Drives the Settings app, so it runs only
    /// when asked: TEST_RUNNER_KEEL_KEYBOARD_TEST=1.
    func testKeelKeyboard() throws {
        guard ProcessInfo.processInfo.environment["KEEL_KEYBOARD_TEST"] == "1" else { throw XCTSkip("set KEEL_KEYBOARD_TEST=1") }
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        // Rows only (a page's title can share the row's name: General → Keyboard → "Keyboards"), from the top.
        func tapCell(_ label: String, fromTop: Bool = true) {
            let c = settings.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ AND (elementType == %d OR elementType == %d)",
                label, XCUIElement.ElementType.cell.rawValue, XCUIElement.ElementType.button.rawValue)).firstMatch
            _ = c.waitForExistence(timeout: 3)
            if fromTop { for _ in 0..<3 where !(c.exists && c.isHittable) { settings.swipeDown(velocity: .fast) } }
            var n = 0
            while !(c.exists && c.isHittable) && n < 8 { settings.swipeUp(velocity: .slow); n += 1 }
            XCTAssertTrue(c.waitForExistence(timeout: 5), "Settings: no \(label)"); c.tap()
        }
        tapCell("General"); tapCell("Keyboard"); tapCell("Keyboards")
        if !settings.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Keel' AND (elementType == %d OR elementType == %d)",
                XCUIElement.ElementType.cell.rawValue, XCUIElement.ElementType.button.rawValue)).firstMatch.waitForExistence(timeout: 2) {
            tapCell("Add New Keyboard")
            // Find it with the sheet's search ("Keel" alone also matches the status bar's "◀ Keel" back link).
            let search = settings.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap(); search.typeText("Keel")
            checkpoint("kb-add-list")
            let row = settings.cells.matching(NSPredicate(format: "label CONTAINS 'Keel'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), "Keel isn't in Add New Keyboard"); row.tap()
        }
        let keelRow = settings.cells.matching(NSPredicate(format: "label BEGINSWITH 'Keel'")).firstMatch
        XCTAssertTrue(keelRow.waitForExistence(timeout: 5), "Keel isn't in Keyboards"); keelRow.tap()
        let fullAccess = settings.switches.firstMatch
        XCTAssertTrue(fullAccess.waitForExistence(timeout: 5))
        if (fullAccess.value as? String) != "1" {
            fullAccess.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()       // the switch itself, not the label
            let allow = settings.alerts.buttons.matching(NSPredicate(format: "label == 'Allow'")).firstMatch
            if allow.waitForExistence(timeout: 4) { allow.tap() }
        }
        checkpoint("kb0-settings")
        XCTAssertEqual(fullAccess.value as? String, "1", "Full Access didn't turn on")

        app.activate()
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20))
        tap(app.buttons["The Captain"].firstMatch)
        let box = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Ask or tell Keel'")).firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 5)); box.tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch    // the placeholder goes once there's text
        // Switch keyboards until the Keel keyboard is up.
        let mic = app.descendants(matching: .any)["Dictate with Keel Voice"]
        var n = 0
        while !mic.exists && n < 6 {
            let globe = app.buttons.matching(NSPredicate(format: "label == 'Next keyboard' OR label == 'Next Keyboard' OR label == 'Emoji'")).firstMatch
            // No on-screen keyboard at all: turn off I/O → Keyboard → Connect Hardware Keyboard in the simulator.
            if globe.waitForExistence(timeout: 3) { globe.tap() } else { break }
            _ = mic.waitForExistence(timeout: 3)                 // the first time, the keyboard takes a moment to start
            n += 1
        }
        XCTAssertTrue(mic.waitForExistence(timeout: 5), "the Keel keyboard didn't come up")
        // A full keyboard: type "Hi" with its keys (the capital comes by itself at the start).
        app.keys["H"].tap(); app.keys["i"].tap()                 // shift comes on by itself at the start
        XCTAssertEqual(field.value as? String, "Hi", "typing with the Keel keyboard")
        // Slide to type: t → o is "to", with the space put in for you.
        app.keys["t"].press(forDuration: 0.05, thenDragTo: app.keys["o"])
        XCTAssertEqual(field.value as? String, "Hi to", "slide to type")
        // Autocorrect as you finish a word, and Delete straight after puts back what you typed.
        app.keys["space"].tap()
        for k in ["t", "e", "h", "space"] { app.keys[k].tap() }
        XCTAssertEqual(field.value as? String, "Hi to the ", "autocorrect")
        for k in ["d", "o", "n"] { app.keys[k].tap() }
        app.keys["numbers"].tap(); app.keys["'"].tap(); app.keys["t"].tap(); app.keys["space"].tap()
        XCTAssertEqual(field.value as? String, "Hi to the don’t ", "an apostrophe keeps the word whole")
        checkpoint("kb1-keyboard")
        // Emoji: the emoji key opens the grid; tap one; ABC goes back to the letters.
        tap(app.keys["Emoji"])
        let laugh = app.keys["😂"].firstMatch
        XCTAssertTrue(laugh.waitForExistence(timeout: 5), "the emoji keyboard didn't open")
        checkpoint("kb1b-emoji")
        laugh.tap()
        XCTAssertTrue((field.value as? String ?? "").hasSuffix("😂"), "emoji typed")
        tap(app.buttons["letters"])
        XCTAssertTrue(app.keys["t"].waitForExistence(timeout: 3), "back to letters")
        mic.tap()
        let on = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Keel Voice is on' OR label BEGINSWITH 'Starting Keel Voice'")).firstMatch
        XCTAssertTrue(on.waitForExistence(timeout: 10), "the keyboard didn't open Keel's session")
        checkpoint("kb2-session")
        app.buttons.matching(NSPredicate(format: "label == 'Done'")).firstMatch.tap()
        checkpoint("kb3-back-listening")
        // Leave the simulator on the standard keyboard, so later tests can type.
        let next = app.buttons.matching(NSPredicate(format: "label == 'Next keyboard'")).firstMatch
        if next.waitForExistence(timeout: 3) { next.tap() }
    }

    /// Typing a meal as fast as the keys can go loses nothing, even while suggestions come and go underneath.
    /// Scan by number: a wrong digit is refused, a real product shows how far to trust it, and a typed weight counts.
    func testScanChecksWhatItReads() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        app.open(URL(string: "com.keel.app://tool/body")!)
        let food = app.buttons.matching(NSPredicate(format: "label == 'Food'")).firstMatch
        XCTAssertTrue(food.waitForExistence(timeout: 15)); food.tap()
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'barcode'")).firstMatch)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons.matching(NSPredicate(format: "label == 'Allow'")).firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        let number = app.textFields["Barcode number"]
        XCTAssertTrue(number.waitForExistence(timeout: 8), "no place to type a barcode")
        number.tap(); number.typeText("044000032028")
        app.buttons["Look up"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'a digit is off'")).firstMatch.waitForExistence(timeout: 3), "a wrong digit was looked up")
        checkpoint("scan-1-wrong-digit")
        number.tap(); number.typeText(XCUIKeyboardKey.delete.rawValue + "9")
        app.buttons["Look up"].tap()
        let grams = app.textFields["scan.grams"]
        guard grams.waitForExistence(timeout: 20) else { return }              // the food database didn't answer
        checkpoint("scan-2-result")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard covers the result")
        grams.tap(); Thread.sleep(forTimeInterval: 0.6); grams.typeText("34")
        checkpoint("scan-3-grams")
        XCTAssertEqual(grams.value as? String, "34")
        app.buttons["scan.fix"].tap()
        XCTAssertTrue(app.navigationBars["Fix the numbers"].waitForExistence(timeout: 5))
        checkpoint("scan-4-fix")
    }

    func testMealBoxKeepsEveryLetter() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        app.open(URL(string: "com.keel.app://tool/body")!)
        let food = app.buttons.matching(NSPredicate(format: "label == 'Food'")).firstMatch
        XCTAssertTrue(food.waitForExistence(timeout: 15)); food.tap()
        let box = app.descendants(matching: .any).matching(identifier: "meal.box").firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 8), "no meal box")
        box.tap()
        for t in ["half a dozen wings, mac and cheese and soup", "eggs", " and toast at 8, chicken salad for lunch", "pizza with extra mushrooms and olives", "coffee with milk and two slices of banana bread"] {
            let before = (box.value as? String) ?? ""
            let had = before == "What did you eat?" ? "" : before
            box.typeText(t)
            let want = (had + t).lowercased()
            let done = expectation(for: NSPredicate { _, _ in ((box.value as? String) ?? "").lowercased() == want }, evaluatedWith: nil)
            if XCTWaiter().wait(for: [done], timeout: 4) != .completed { XCTFail("typed “\(want)”, box has “\((box.value as? String) ?? "")”") }
            box.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: want.count + 3))
        }
        // Log it, then take it back: Undo has to be reachable on this page, not hidden behind it.
        box.typeText("half a dozen wings and rice")
        tap(app.buttons["Log it"].firstMatch)
        let range = app.descendants(matching: .any).matching(identifier: "meal.range").firstMatch
        XCTAssertTrue(range.waitForExistence(timeout: 8), "no card")
        tap(app.navigationBars["Log a meal"].buttons["Log it"])
        let logged = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] '715 of'")).firstMatch
        XCTAssertTrue(logged.waitForExistence(timeout: 4), "wings and rice are 715 calories")
        let undo = app.buttons.matching(identifier: "undo.button").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(undo, "Undo can't be reached")
        undo?.tap()
        XCTAssertTrue(logged.waitForNonExistence(timeout: 5), "Undo didn't take the meal back")
    }

    /// Body → Food: the food actions (Search, Snap meal, Barcode, History) as one calm strip.
    func testFoodActions() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        let body = find("Body")
        clearOfBar(body)
        tap(body)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Food'")).firstMatch)
        let snap = find("Snap meal")
        clearOfBar(snap)
        XCTAssertTrue(snap.waitForExistence(timeout: 5), "no food actions")
        checkpoint("food-actions")
    }

    /// Notes → Record: the meeting screen's bottom content must sit above the floating tab bar.
    /// Screens opened from a tab (here AI Meeting Notes) hide the floating bar, so nothing at the bottom is covered;
    /// going back brings it back.
    func testMeetingScreenClearsTabBar() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        tap(tab("notes"))
        tap(find("Record"))
        XCTAssertTrue(app.navigationBars["AI Meeting Notes"].waitForExistence(timeout: 8))
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: barButton("log"))
        wait(for: [gone], timeout: 3)
        checkpoint("meeting-screen")
        tap(app.navigationBars["AI Meeting Notes"].buttons.element(boundBy: 0))
        XCTAssertTrue(barButton("log").waitForExistence(timeout: 3), "the bar didn't come back")
    }

    /// The calendar: the label follows the arrows, and every view scrolls to earlier and later.
    func testCalendarScrollsBothWays() {
        app.terminate(); app.launchArguments += ["-calendar.design.layout.phone", "clearDay"]; app.launch()
        tap(tab("calendar"))
        let place = app.staticTexts["calendar.where"], back = app.buttons["calendar.today"], list = app.scrollViews["calendar.scroll"]
        func says(_ text: String, _ line: UInt = #line) {
            let ok = expectation(for: NSPredicate(format: "label == %@", text), evaluatedWith: place)
            XCTAssertEqual(XCTWaiter().wait(for: [ok], timeout: 5), .completed, "says \(place.label), not \(text)", line: line)
        }
        for (view, here, next, last) in [("Day", "Today", "Tomorrow", "Yesterday"), ("Week", "This week", "Next week", "Last week"), ("Month", "This month", "Next month", "Last month")] {
            tap(app.buttons.matching(NSPredicate(format: "label == %@", view)).firstMatch)
            says(here); checkpoint("cal-\(view)-1")
            XCTAssertFalse(back.exists)
            tap(app.buttons["Next"]); says(next); checkpoint("cal-\(view)-2")
            tap(back); says(here)
            tap(app.buttons["Previous"]); says(last)
            tap(back); says(here)
            list.swipeDown(velocity: .fast); list.swipeDown(velocity: .fast)
            XCTAssertTrue(place.label.hasSuffix("ago") || place.label == last, "scrolling up stayed on \(place.label)")
            checkpoint("cal-\(view)-3")
            tap(back); says(here)
            for _ in 0..<3 { list.swipeUp(velocity: .fast) }
            XCTAssertTrue(place.label.hasPrefix("In ") || place.label == next, "scrolling down stayed on \(place.label)")
            checkpoint("cal-\(view)-4")
            tap(back); says(here)
        }
        // A short scroll in the month, as in the picture that showed days through the title.
        list.swipeUp(velocity: .slow); checkpoint("cal-Month-5")
    }

    /// A flick that starts on an all-day event scrolls the page like any other (it was a dead spot).
    func testCalendarScrollsFromAnAllDayEvent() {
        app.terminate(); app.launchArguments += ["-calendar.design.layout.phone", "clearDay", "-KeelDemoAllDay", "YES"]; app.launch()
        tap(tab("calendar"))
        tap(app.buttons.matching(NSPredicate(format: "label == 'Month'")).firstMatch)
        let chip = app.buttons["Demo all day"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 8))
        let was = chip.frame.minY, from = chip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -230)), withVelocity: .fast, thenHoldForDuration: 0)
        Thread.sleep(forTimeInterval: 0.7)
        XCTAssertTrue(!chip.exists || chip.frame.minY < was - 100, "the page didn't move")
    }

    /// Every account in one list by time received, with a way back in for the one that's signed out.
    func testInboxMixesEveryAccount() {
        app.terminate(); app.launchArguments += ["-KeelDemoInboxes", "YES"]; app.launch()
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        tap(tab("inbox"))
        XCTAssertTrue(app.buttons["Sign in to alex.old@example.com"].waitForExistence(timeout: 5), "nothing says an account stopped")
        checkpoint("cal-inbox-top")
        app.swipeUp(velocity: .slow)
        // Only rows on screen: the list keeps off-screen ones in odd places.
        let order = ["Old 1", "Jordan Lee", "Home 2", "Old 2"].map { app.staticTexts[$0].firstMatch }
        for e in order { XCTAssertTrue(e.exists && e.isHittable, "an account's mail is missing") }
        XCTAssertEqual(order.map(\.frame.minY), order.map(\.frame.minY).sorted(), "not in the order it arrived")
        checkpoint("cal-inbox-mixed")
    }

    /// Tapping a day after scrolling away from the picked one: its month stays put and its plan opens under it.
    func testCalendarDayAfterScrolling() {
        app.terminate(); app.launchArguments += ["-calendar.design.layout.phone", "clearDay"]; app.launch()
        tap(tab("calendar"))
        tap(app.buttons.matching(NSPredicate(format: "label == 'Month'")).firstMatch)
        let list = app.scrollViews["calendar.scroll"], place = app.staticTexts["calendar.where"]
        for _ in 0..<2 { list.swipeUp(velocity: .fast) }
        Thread.sleep(forTimeInterval: 1.5)
        checkpoint("cal-after-flicks")
        // Two flicks can stop inside the picked day's plan, which is longer than the screen: go on to the next month.
        func onScreen() -> XCUIElement? { app.buttons.matching(NSPredicate(format: "label CONTAINS ' planned, '")).allElementsBoundByIndex.first { $0.isHittable && $0.frame.minY > 420 && $0.frame.maxY < 700 } }
        var day = onScreen()
        for _ in 0..<4 where day == nil { list.swipeUp(velocity: .slow); Thread.sleep(forTimeInterval: 1); day = onScreen() }
        guard let day else { return XCTFail("no day on screen") }
        let name = day.label, was = place.label
        day.tap(); Thread.sleep(forTimeInterval: 1.5)
        let same = app.buttons[name]
        XCTAssertTrue(same.isHittable && same.isSelected, "\(name) went off screen")
        checkpoint("cal-tap-" + was.replacingOccurrences(of: " ", with: "-"))
        for t in ["tasks", "inbox", "notes"] { tap(tab(t)); Thread.sleep(forTimeInterval: 1); app.swipeUp(velocity: .slow); checkpoint("cal-bar-" + t) }
    }

    /// Home: the Compass button is in the top bar, and Edit Home changes the top part (wave chart off, 3 waypoints).
    func testHomeCustomize() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        tap(tab("today"))
        let compass = app.buttons["Compass"].firstMatch
        XCTAssertTrue(compass.waitForExistence(timeout: 5), "no Compass button on Home")
        checkpoint("home1-before")
        tap(compass)
        XCTAssertTrue(app.navigationBars["Compass"].waitForExistence(timeout: 5), "Compass didn't open")
        tap(app.navigationBars["Compass"].buttons.element(boundBy: 0))
        XCTAssertTrue(app.buttons["Today settings"].waitForExistence(timeout: 5), "Settings must stay visible on Today")
        compass.press(forDuration: 0.8)                                   // hold: Edit your cards
        tap(app.buttons["Edit your cards"].firstMatch)
        let wave = app.switches.matching(NSPredicate(format: "label CONTAINS 'Wave chart'")).firstMatch
        var n = 0
        while !(wave.exists && wave.isHittable) && n < 8 { app.swipeUp(velocity: .slow); n += 1 }
        let knob = wave.switches.firstMatch
        (knob.exists ? knob : wave).tap()
        XCTAssertEqual(wave.value as? String, "0", "the wave chart switch didn't turn off")
        tap(find("Waypoints shown"))
        tap(app.buttons["3"].firstMatch)
        checkpoint("home2-editor")
        tap(app.buttons["Done"].firstMatch)
        checkpoint("home3-after")
// The choices stick: open it again and the switch is off and the picker says 3.
        compass.press(forDuration: 0.8)
        tap(app.buttons["Edit your cards"].firstMatch)
        n = 0
        while !(wave.exists && wave.isHittable) && n < 8 { app.swipeUp(velocity: .slow); n += 1 }
        XCTAssertEqual(wave.value as? String, "0", "the wave chart came back")
        let shown = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Waypoints shown'"))
        XCTAssertTrue(shown.allElementsBoundByIndex.contains { $0.label.contains("3") || ($0.value as? String)?.contains("3") == true }, "waypoint limit didn't apply")
    }

    /// Notes: open a page, start editing a line, and see the formatting tools.
    func testNoteFormatting() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        tap(tab("notes"))
        tap(find("Weekly planning"))
        let line = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Keep mornings'")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5), "page didn't open")
        tap(line)
        sleep(1)
        checkpoint("note1-editing")
        let format = app.buttons["Format"].firstMatch
        if format.waitForExistence(timeout: 3) {
            tap(format)
            checkpoint("note2-format")
        }
    }

    /// Notes speed: open a long page, scroll it, and type into a line (for profiling).
    func testNoteTypingLongPage() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        tap(tab("notes"))
        tap(find("Long plan (demo)"))
        let line = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'A-roll at the desk'")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 8), "long page didn't open")
        for _ in 0..<4 { app.swipeUp(velocity: .fast) }
        for _ in 0..<2 { app.swipeDown(velocity: .fast) }
        let target = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'A-roll at the desk'")).element(boundBy: 2)
        tap(target)
        app.typeText(" and a second idea typed quickly to measure lag")
        checkpoint("note-long-typing")
    }

    /// The Captain's wheel: suggestions for the time of day, Log, Speak and Talk out my tasks.
    func testCaptainWheel() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        tap(barButton("log"))
        XCTAssertTrue(app.navigationBars["Ask the Captain"].waitForExistence(timeout: 10), "the Captain didn't open")
        XCTAssertTrue(app.buttons["Log something"].exists, "no Log on the Captain")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Talk out my tasks'")).firstMatch.exists, "no Talk out my tasks")
        checkpoint("captain-wheel")
        tap(app.navigationBars["Ask the Captain"].buttons["Close"])
    }

    /// Body Experiments: start one from the ideas and see it listed.
    func testBodyExperiments() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        let body = find("Body")
        clearOfBar(body)
        tap(body)
        checkpoint("exp0-body")
        let exp = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Experiments'")).firstMatch
        XCTAssertTrue(exp.waitForExistence(timeout: 5), "no Experiments card on Body")
        exp.tap()
        sleep(1)
        checkpoint("exp1-after-tap")
        XCTAssertTrue(app.navigationBars["Experiments"].waitForExistence(timeout: 5), "Experiments didn't open")
        tap(find("New experiment"))
        tap(find("Does caffeine after 2 PM hurt my sleep?"))
        tap(app.buttons["Start"])
        XCTAssertTrue(find("Does caffeine after 2 PM hurt my sleep?").waitForExistence(timeout: 5), "experiment not listed")
        checkpoint("experiments")
    }

    /// Inbox speed with a big mailbox (profiling): open Inbox, scroll, open an email, come back.
    func testInboxScrollBig() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        tap(tab("inbox"))
        sleep(2)
        for _ in 0..<6 { app.swipeUp(velocity: .fast) }
        for _ in 0..<3 { app.swipeDown(velocity: .fast) }
        app.cells.firstMatch.tap()
        sleep(1)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        for _ in 0..<4 { app.swipeUp(velocity: .fast) }
    }

    /// Focus: Scheduled blocks and Keel Pause open from the Focus screen.
    func testFocusBlockingScreens() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        let bar = app.buttons.matching(NSPredicate(format: "label == 'Start a focus session'")).firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "no Focus bar")
        bar.tap()
        let sched = find("Scheduled blocks")
        clearOfBar(sched)
        tap(sched)
        XCTAssertTrue(app.navigationBars["Scheduled blocks"].waitForExistence(timeout: 5), "Scheduled blocks didn't open")
        checkpoint("scheduled-blocks")
        app.navigationBars["Scheduled blocks"].buttons.element(boundBy: 0).tap()
        tap(find("Keel Pause"))
        XCTAssertTrue(app.navigationBars["Keel Pause"].waitForExistence(timeout: 5), "Keel Pause setup didn't open")
        checkpoint("keel-pause")
    }

    /// Settings → How Keel Works: chapters, a chapter, and search.
    func testGuide() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        tap(app.buttons["Settings"])
        tap(find("How Keel Works"))
        XCTAssertTrue(app.navigationBars["How Keel works"].waitForExistence(timeout: 5))
        checkpoint("guide1-chapters")
        let voice = app.descendants(matching: .any)["guide.voice"].firstMatch
        var tries = 0
        while !(voice.exists && voice.isHittable) && tries < 12 { app.swipeUp(velocity: .slow); tries += 1 }
        voice.tap()
        XCTAssertTrue(app.navigationBars["Keel Voice & the keyboard"].waitForExistence(timeout: 5), "the Keel Voice chapter didn't open")
        checkpoint("guide2-voice")
    }

    /// Routines on the Voyage (on Today): tick steps, skip one today, take one out, tick a whole routine, edit.
    func testRoutinesOnVoyage() {
        app.terminate(); app.launchArguments += ["-home.chart.style", "voyage"]; app.launch()   // these steps live on the Voyage route view
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        let morning = find("Morning routine")
        app.swipeUp(velocity: .slow)                         // a little room below it for the steps
        scrollTo(morning)
        checkpoint("r1-voyage-collapsed")
        tap(morning)
        checkpoint("r2-morning-expanded")
        tap(app.buttons["Mark Shower done"])
        checkpoint("r3-ticked-a-step")
        tap(app.buttons["More for Get dressed"]); tap(find("Skip today"))
        checkpoint("r4-skipped-today")
        tap(app.buttons["More for Breakfast"]); tap(find("Remove from routine"))
        checkpoint("r5-removed-step")
        let leaving = app.buttons["Mark Leaving the house routine done"]
        scrollTo(leaving)
        tap(leaving)
        checkpoint("r6-whole-routine-done")
        scrollTo(find("Edit routine"))
        tap(find("Edit routine"))
        checkpoint("r7-edit-routine")
        tap(app.buttons["Cancel"])
    }

    /// The options from the wider research: overload guard on Today, rest mode, flyer scan, meds safety,
    /// journal chat, focus together, energy curve and groceries to Reminders.
    func testWiderOptions() {
        app.terminate()
        app.launchArguments += ["-KeelDemoOverload", "YES"]        // an overfull day at any hour (the card compares with hours left)
        app.launch()
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 30), "tab bar never appeared")
        let guardCard = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Today holds'")).firstMatch
        XCTAssertTrue(guardCard.waitForExistence(timeout: 10), "overload guard didn't show for an overfull day")
        checkpoint("w01-overload-guard")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Keep these'")).firstMatch)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Kept'")).firstMatch.waitForExistence(timeout: 5), "keeping didn't confirm")
        checkpoint("w02-kept")
        tap(app.buttons["Undo"])
        for (id, title, shot) in [("rest", "Rest mode", "w03-rest"), ("flyer", "Scan a flyer", "w04-flyer"), ("meds", "Medications", "w05-meds"),
                                  ("journalChat", "Talk it through", "w06-journal-chat"), ("focusRoom", "Focus Room", "w07-focus-room"),
                                  ("lighten", "What stays today", "w08-choose")] {
            openTool(id)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 8), "\(title) didn't open")
            if id == "meds" { scrollTo(find("Check my medicines together")) }
            if id == "focusRoom" { scrollTo(find("Focus with someone")) }
            if id == "rest" {
                checkpoint(shot)
                tap(find("Start rest mode"))
                closeSheet()
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Rest mode until'")).firstMatch.waitForExistence(timeout: 8), "rest banner missing on Today")
                checkpoint("w03b-rest-on-today")
                continue
            }
            checkpoint(shot)
            closeSheet()
        }
    }

    /// Tasks → ⋯ → Select Tasks: the bar of actions must sit above the tab bar, where it can be tapped.
    func testTaskSelectBar() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        tap(tab("tasks"))
        tap(app.buttons["tasks.more"])
        tap(app.buttons["Select Tasks"])
        let row = app.cells.matching(NSPredicate(format: "label CONTAINS 'Book dentist' OR label CONTAINS 'Pick up dry'")).firstMatch
        if row.waitForExistence(timeout: 5) { row.tap() } else { app.cells.element(boundBy: 2).tap() }
        let complete = app.buttons["Complete"]
        XCTAssertTrue(complete.waitForExistence(timeout: 5), "no selection bar")
        checkpoint("select-bar")
        XCTAssertTrue(complete.isHittable, "selection bar is hidden behind the tab bar")
        let focusBar = app.buttons["Start a focus session"]
        if focusBar.exists { XCTAssertFalse(focusBar.isHittable, "the tab bar should step aside while selecting") }
    }

    /// Build 250: jobs on Today, theme days, the checklist maker, an Add to Keel link and printing.
    func testThemesJobsChecklists() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        // The demo's three Bedtime tasks fold into one job on Today.
        let job = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Bedtime, 3 steps'")).firstMatch
        scrollTo(job)
        XCTAssertTrue(job.exists, "same-list tasks weren't grouped into one job")
        checkpoint("j1-job-on-today")
        job.tap()
        checkpoint("j2-job-open")

        openTool("themeDays")
        XCTAssertTrue(app.navigationBars["Theme days"].waitForExistence(timeout: 8), "Theme days didn't open")
        checkpoint("j3-theme-days")
        closeSheet()

        openTool("checklist")
        XCTAssertTrue(app.navigationBars["Make a checklist"].waitForExistence(timeout: 8), "checklist maker didn't open")
        // Named, not "the first box": the page behind has one too, and while this one opens it can come first.
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'What do you need to get done?'")).firstMatch
        tap(field)
        field.typeText("I need to clean out my shed")
        tap(app.buttons["Make my checklist"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' steps'")).firstMatch.waitForExistence(timeout: 40), "no checklist was made")
        checkpoint("j4-checklist")
        scrollTo(app.buttons["A checklist page in Notes"])
        tap(app.buttons["A checklist page in Notes"])
        checkpoint("j5-saved")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Saved to Notes'")).firstMatch.waitForExistence(timeout: 5))
        closeSheet()

        // An Add to Keel link asks before adding.
        let payload = #"{"v":1,"t":"Pack for the trip","i":["Passport","Chargers","Meds"],"k":"note"}"#
        let b64 = Data(payload.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        app.open(URL(string: "com.keel.app://add?c=\(b64)")!)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.buttons["Open"].waitForExistence(timeout: 2) { springboard.buttons["Open"].tap() }
        XCTAssertTrue(app.navigationBars["Add to Keel"].waitForExistence(timeout: 8), "the link didn't open the Add sheet")
        checkpoint("j5-add-link")
        tap(app.navigationBars["Add to Keel"].buttons["Add"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Added'")).firstMatch.waitForExistence(timeout: 5))
        tap(app.navigationBars["Add to Keel"].buttons["Done"])
    }

    /// Weekly, monthly and yearly goals: add a countable goal for the week, count one, and see it on the Month/Year tabs.
    func testPeriodGoals() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 20), "tab bar never appeared")
        openTool("goals")
        XCTAssertTrue(app.navigationBars["Goals"].waitForExistence(timeout: 8), "Goals didn't open")
        let goalTabs = app.segmentedControls.containing(.button, identifier: "Big picture").firstMatch      // Goals' own tabs (Calendar has a Week too)
        tap(goalTabs.buttons["Week"])
        tap(app.buttons["Add a goal for this week"])
        XCTAssertTrue(app.navigationBars["New goal"].waitForExistence(timeout: 8), "the new-goal sheet didn't open")
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'e.g. Work out 3 times'")).firstMatch
        tap(field); field.typeText("Work out")
        let count = app.switches["Count it"]
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        count.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()     // the switch itself, not its label
        tap(app.navigationBars["New goal"].buttons["Add"])
        let row = app.staticTexts["Work out"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the week goal didn't appear")
        let plus = app.buttons.matching(identifier: "Add one to Work out").allElementsBoundByIndex.first { $0.isHittable }   // Today's card has one too, underneath
        XCTAssertNotNil(plus, "no visible +1 button")
        plus?.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '1 of 3'")).firstMatch.waitForExistence(timeout: 5), "counting didn't work")
        checkpoint("g1-week-goals")
        tap(goalTabs.buttons["Year"])
        checkpoint("g2-year-goals")
    }

    /// A family space on a local test server (TEST_RUNNER_KEEL_SPACE): messages, a shared project and a shared page.
    func testSpaceTogether() throws {
        guard let space = ProcessInfo.processInfo.environment["KEEL_SPACE"] else { throw XCTSkip("no test space") }
        app.terminate()
        app.launchArguments += ["-KeelDemoSpace", space, "-keel.server.address", "http://127.0.0.1:8799"]
        app.launch()
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 30), "tab bar never appeared")
        openTool("spaces")
        tap(app.buttons["Family"].firstMatch)
        tap(app.buttons["space.messages"])
        XCTAssertTrue(app.staticTexts["Can you grab milk?"].waitForExistence(timeout: 10), "the message from the space didn't show")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Add to my Keel'")).firstMatch.exists, "the sent task has no Add button")
        let field = app.textFields["chat.field"]
        tap(field); field.typeText("On it")
        tap(app.buttons["chat.send"])
        XCTAssertTrue(app.staticTexts["On it"].waitForExistence(timeout: 8), "my message didn't send")
        checkpoint("s1-chat")
        goBack()
        checkpoint("s1b-space")
        let project = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Garage cleanout'")).firstMatch
        scrollTo(project)
        tap(project)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Sort tools'")).firstMatch.waitForExistence(timeout: 10), "the project's task didn't show")
        let add = app.textFields["project.newTask"]
        tap(add); add.typeText("Sweep the floor\n")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Sweep the floor'")).firstMatch.waitForExistence(timeout: 8), "the new project task didn't show")
        checkpoint("s2-project")
        goBack()
        let page = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Groceries'")).firstMatch
        scrollTo(page)
        tap(page)
        XCTAssertTrue(app.textFields.matching(NSPredicate(format: "value == 'milk'")).firstMatch.waitForExistence(timeout: 10), "the shared page didn't load")
        checkpoint("s3-page")
    }

    /// Teams, with two made-up teams: the rail, channels, shared work, and the chips on Today.
    func testTeams() {
        app.terminate()
        app.launchArguments += ["-KeelDemoTeams", "YES"]
        app.launch()
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 30), "tab bar never appeared")
        openTool("messages")
        XCTAssertTrue(app.buttons["channel.launch"].waitForExistence(timeout: 10), "the team's channels didn't show")
        checkpoint("t1-teams")
        tap(app.buttons["teams.people"])
        XCTAssertTrue(app.staticTexts["Jo Park"].waitForExistence(timeout: 5), "the people page is empty")
        checkpoint("t2-people")
    }

    /// Harbor, the tiles home (launched with -KeelDemoHarbor and the owner's family day).
    func testHarborHome() {
        app.terminate()
        app.launchArguments += ["-KeelDemoHarbor", "YES", "-KeelDemoJobs", "YES"]
        app.launch()
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 30), "tab bar never appeared")
        XCTAssertTrue(app.buttons["harbor.start"].waitForExistence(timeout: 10), "no next-step tile with Start")
        checkpoint("h1-harbor")
        let water = app.buttons["harbor.action.Water"]
        app.swipeUp()
        XCTAssertTrue(water.waitForExistence(timeout: 5), "no quick actions")
        XCTAssertTrue(app.buttons["harbor.action.Focus"].exists && app.buttons["harbor.action.Captain"].exists, "quick actions missing")
        checkpoint("h2-harbor-lower")
        app.swipeDown(); app.swipeDown()
        app.buttons["Compass"].firstMatch.press(forDuration: 1.0)          // hold Compass: Edit your cards
        tap(app.buttons["Edit your cards"].firstMatch)
        XCTAssertTrue(app.navigationBars["Edit Today"].waitForExistence(timeout: 8), "Edit Today didn't open")
        checkpoint("h3-edit-tiles")
        scrollTo(app.switches["Use the classic Today"])
        XCTAssertTrue(app.switches["Use the classic Today"].exists, "no way back to the classic Today")
        tap(app.navigationBars["Edit Today"].buttons["Done"])
        tap(app.buttons["harbor.start"])
        checkpoint("h4-started")
    }

    /// The Captain moves a task you name, shows it, and puts it back; a question brings rows you can open.
    func testCaptain() {
        openTool("ask")
        let box = app.descendants(matching: .any)["captain.box"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 10), "the Captain didn't open")
        checkpoint("cap1-intro")
        func say(_ s: String) { box.tap(); box.typeText(s); app.buttons["captain.send"].tap() }
        say("Move my dentist task to tomorrow at 3pm")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Moved “Book dentist appointment” to tomorrow at 3'")).firstMatch.waitForExistence(timeout: 5), "not moved")
        checkpoint("cap2-moved")
        app.buttons["captain.undo"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Undone.'")).firstMatch.waitForExistence(timeout: 5), "no undo")
        say("What should I do next?")
        let more = app.buttons["Start a 25 minute focus"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), "no next steps")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(more.isHittable, "the new answer is hidden")
        checkpoint("cap3-next")
    }

    /// First run (launched with -KeelDemoOnboarding): the welcome tour connects apps and walks through each part of Keel.
    func testWelcomeTour() {
        app.terminate()
        app.launchArguments += ["-KeelDemoOnboarding", "YES"]
        app.launch()
        let next = app.buttons["tour.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 30), "the welcome tour didn't show")
        checkpoint("w1-welcome")
        tap(next); tap(next)
        XCTAssertTrue(app.buttons["tour.try.capture"].waitForExistence(timeout: 5), "swiping the tour didn't reach Notes")
        checkpoint("w3-tour-notes")
        for _ in 0..<6 { tap(next) }
        XCTAssertTrue(app.buttons["tour.try.sos"].waitForExistence(timeout: 5), "the tour didn't reach the last part")
        tap(app.buttons["Set up Keel"])
        XCTAssertTrue(app.staticTexts["Setup takes about 3 minutes"].waitForExistence(timeout: 8), "setup doesn't say how long it takes")
        checkpoint("w4-setup-plan")
        tap(app.buttons["Start"])
        let cont = app.buttons["Continue"]
        XCTAssertTrue(app.staticTexts["Connect your apps"].waitForExistence(timeout: 8), "no connect step")
        XCTAssertTrue(app.staticTexts["onboarding.connectedCount"].exists, "no connected count")
        XCTAssertTrue(app.buttons["connect.mail"].exists, "no email connector")
        checkpoint("w2-connect")
        tap(app.buttons["connect.mail"])
        let done = app.navigationBars.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8), "email setup didn't open")
        tap(done)
        tap(cont)
        if app.staticTexts["Pick your calendars"].waitForExistence(timeout: 3) { checkpoint("w2b-calendars"); tap(cont) }
        XCTAssertTrue(app.staticTexts["Make it yours"].waitForExistence(timeout: 8), "no make-it-yours step")
        tap(cont)   // make it yours
        checkpoint("w5-claude")
        let useInClaude = app.buttons["onboarding.useInClaude"]
        XCTAssertTrue(useInClaude.waitForExistence(timeout: 5), "no Use Keel in Claude link")
        tap(useInClaude)
        XCTAssertTrue(app.navigationBars["Use Keel in Claude"].waitForExistence(timeout: 8), "Use Keel in Claude didn't open")
        checkpoint("w6-use-in-claude")
        tap(app.navigationBars.buttons["Done"].firstMatch)
        tap(cont)
        let open = app.buttons["Open Today"]
        XCTAssertTrue(open.waitForExistence(timeout: 8), "no last step")
        tap(open)
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 15), "the tour didn't finish into the app")
    }

    /// Someone new who sets up later gets a simple Today, and can add to it from a button on the page.
    func testNewUserStartsSimple() {
        app.terminate()
        app.launchArguments += ["-KeelDemoOnboarding", "YES", "-KeelDemoDesign", "clearDay"]
        app.launch()
        let skip = app.buttons["Skip the tour"]
        XCTAssertTrue(skip.waitForExistence(timeout: 30), "the welcome tour didn't show")
        skip.tap()
        tap(app.buttons["Set up later"])
        let add = app.buttons["today.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 15), "no Add to Today")
        Thread.sleep(forTimeInterval: 1.5)
        checkpoint("new-1-today")
        XCTAssertFalse(app.buttons["Your cards"].exists, "a new Today shows the folded cards")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Water,'")).firstMatch.exists, "a new Today shows water")
        for _ in 0..<8 where !add.isHittable || add.frame.maxY > barButton("log").frame.minY - 10 { app.swipeUp() }      // clear of the wheel
        add.tap()
        XCTAssertTrue(app.staticTexts["Most people start with"].waitForExistence(timeout: 5))
        checkpoint("new-2-add")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Look after yourself'")).firstMatch.tap()
        app.buttons["Add 1"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Water,'")).firstMatch.waitForExistence(timeout: 5), "the block wasn't added")
        checkpoint("new-3-added")
    }

    /// Sync while Notes is open (launched with -KeelDemoBigNotes and -KeelDemoSyncStorm by the profiling script):
    /// opens Notes and stays there while saves arrive.
    func testNotesDuringSync() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 30), "tab bar never appeared")
        tap(tab("notes"))
        Thread.sleep(forTimeInterval: 40)
        app.swipeUp(velocity: .slow); app.swipeDown(velocity: .slow)
    }

    /// The owner's day (launched with -KeelDemoJobs): open a job and check nothing overlaps.
    func testJobsLayout() {
        app.terminate()
        app.launchArguments += ["-KeelDemoJobs", "YES"]
        app.launch()
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 30), "tab bar never appeared")
        let job = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Coming Home'")).firstMatch
        scrollTo(job)
        checkpoint("l1-jobs")
        job.tap()
        Thread.sleep(forTimeInterval: 1)
        checkpoint("l2-coming-home-open")
        let anytime = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Anytime'")).firstMatch
        if !app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'My Lineage'")).firstMatch.exists {
            scrollTo(anytime); anytime.tap()                              // jobs with no time are folded under Anytime
        }
        let lineage = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'My Lineage'")).firstMatch
        scrollTo(lineage); lineage.tap()
        Thread.sleep(forTimeInterval: 1)
        checkpoint("l3-two-open")
        app.swipeUp(velocity: .slow)
        checkpoint("l4-scrolled")
    }

    /// Notes speed (profiled with -KeelDemoBigNotes: 800 pages): scroll the list, open and close pages, then scroll and
    /// type in a long page. Attaches to the copy Instruments launched.
    func testNotesPerf() {
        XCTAssertTrue(tab("inbox").waitForExistence(timeout: 30), "tab bar never appeared")
        tap(tab("notes"))
        for _ in 0..<3 { app.swipeUp(velocity: .fast) }
        for _ in 0..<3 { app.swipeDown(velocity: .fast) }
        for i in [1, 2, 3, 4] {
            let page = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Page \(i)")).firstMatch
            guard page.waitForExistence(timeout: 3), page.isHittable else { continue }
            page.tap()
            Thread.sleep(forTimeInterval: 1)
            app.swipeUp(velocity: .fast)
            let back = app.navigationBars.buttons.firstMatch
            if back.waitForExistence(timeout: 3) { back.tap() }
            Thread.sleep(forTimeInterval: 0.5)
        }
        tap(find("Long plan (demo)"))
        let line = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'A-roll at the desk'")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 8), "long page didn't open")
        for _ in 0..<4 { app.swipeUp(velocity: .fast) }
        for _ in 0..<2 { app.swipeDown(velocity: .fast) }
        let target = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'A-roll at the desk'")).element(boundBy: 2)
        tap(target)
        app.typeText(" and a second idea typed quickly to measure how smooth typing feels on a long page.")
        app.typeText("\nA new line, then another sentence to keep typing for a while longer.")
        Thread.sleep(forTimeInterval: 2)
    }

    private func openTool(_ id: String) {
        app.open(URL(string: "com.keel.app://tool/\(id)")!)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let open = springboard.buttons["Open"]
        if open.waitForExistence(timeout: 2) { open.tap() }
    }

    private func closeSheet() {
        let done = app.buttons.matching(NSPredicate(format: "label == 'Done' OR label == 'Close'")).firstMatch
        if done.waitForExistence(timeout: 2) && done.isHittable { done.tap() } else { app.swipeDown(velocity: .fast) }
        _ = tab("inbox").waitForExistence(timeout: 5)
    }

    // MARK: Helpers

    /// After a list becomes a routine, Keel may offer loose tasks that fit it; this test isn't about that, so close it.
    private func closeFitOffer() {
        let offer = app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'Add to'")).firstMatch
        if offer.waitForExistence(timeout: 3) { offer.buttons["Cancel"].tap() }
    }

    /// The back button that's on screen (pushed screens keep hidden bars underneath).
    private func goBack() {
        let back = app.navigationBars.buttons.matching(identifier: "BackButton").allElementsBoundByIndex.first { $0.isHittable }
            ?? app.navigationBars.buttons.allElementsBoundByIndex.first { $0.isHittable }
        back?.tap()
    }

    private func scrollTo(_ e: XCUIElement) {
        var n = 0
        while !(e.exists && e.isHittable) && n < 20 { app.swipeUp(); n += 1 }
    }

    /// The floating bar sits over the bottom of each screen; scroll until `e` is above it so a tap lands on `e`.
    private func clearOfBar(_ e: XCUIElement) {
        let bar = barButton("log")
        guard bar.exists else { return }
        var n = 0
        while e.exists && e.frame.maxY > bar.frame.minY - 90 && n < 6 {
            app.swipeUp(velocity: .slow); n += 1
        }
    }

    /// A button on Keel's floating tab bar ("tab.inbox", "tab.log"…).
    private func barButton(_ id: String) -> XCUIElement { app.descendants(matching: .any)["tab." + id].firstMatch }

    /// A tab by id (today, inbox, calendar, tasks, notes): the floating bar, or the system tab bar in classic looks.
    private func tab(_ id: String) -> XCUIElement {
        let b = barButton(id)
        if b.exists { return b }
        let names = ["today": ["Today", "Helm", "Log", "Bridge"], "calendar": ["Calendar", "Chart"]][id] ?? [id.capitalized]
        return names.lazy.map { self.app.tabBars.buttons[$0] }.first { $0.exists } ?? app.tabBars.buttons[names[0]]
    }

    private func visit(_ name: String, shot: String?) {
        tap(tab(name))
        if let shot { checkpoint(shot) }
        scroll()
    }

    /// Flick down the screen and back, like reading it.
    private func scroll() {
        for _ in 0..<3 { app.swipeUp(velocity: .fast) }
        for _ in 0..<3 { app.swipeDown(velocity: .fast) }
    }

    /// The first element whose label starts with `label`, scrolled into view.
    private func find(_ label: String) -> XCUIElement {
        let e = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ AND (elementType == %d OR elementType == %d OR elementType == %d)",
                                                                     label, XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.cell.rawValue,
                                                                     XCUIElement.ElementType.staticText.rawValue)).firstMatch
        _ = e.waitForExistence(timeout: 3)
        var n = 0
        while !(e.exists && e.isHittable) && n < 20 { app.swipeUp(); n += 1 }
        return e
    }

    private func tap(_ e: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard e.waitForExistence(timeout: 8) else { XCTFail("missing \(e)", file: file, line: line); return }
        e.tap()
    }

    /// Lets the script outside take a simulator screenshot of this exact screen.
    private func checkpoint(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
        guard let dir = syncDir else { return }
        Thread.sleep(forTimeInterval: 1.0)                       // let the screen settle
        FileManager.default.createFile(atPath: "\(dir)/\(name).ready", contents: nil)
        let done = "\(dir)/\(name).done"
        let until = Date().addingTimeInterval(20)
        while !FileManager.default.fileExists(atPath: done) && Date() < until { Thread.sleep(forTimeInterval: 0.2) }
    }
}
