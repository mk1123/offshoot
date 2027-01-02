import XCTest

/// Drives the app with touches and the on-screen keyboard, on made-up notes.
final class PhoneTests: XCTestCase {
    private let app = XCUIApplication()
    private var note: XCUIElement { app.textViews.firstMatch }
    private var text: String { note.value as? String ?? "" }
    private var title: XCUIElement { app.buttons["title"] }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["--reset"]
        app.launch()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
    }

    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func waitFor(_ what: String, _ test: @escaping () -> Bool) {
        let done = expectation(for: NSPredicate { _, _ in test() }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 5), .completed, "\(what). Title: \(title.label). Text: \(text)")
    }

    private func open(_ name: String) {
        title.tap()
        let field = app.textFields["find"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(name + "\n")
        waitFor("opens \(name)") { self.title.label == name }
    }

    /// `note.tap()` would touch the note's top left corner, so this names a place in the empty space.
    private func tapBelowText() { note.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap() }

    /// Swipes along the bottom bar.
    private func swipeBar(right: Bool) {
        let from = title.coordinate(withNormalizedOffset: CGVector(dx: right ? 0.1 : 0.9, dy: 0.5))
        from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: right ? 230 : -230, dy: 0)))
    }

    func testOpensOnTheLastNoteAndSwipesBackAndForward() {
        waitFor("starts on the newest note") { self.title.label == "Third places" }
        open("Letters")
        swipeBar(right: true)
        waitFor("swiping right goes to the previous note") { self.title.label == "Third places" }
        swipeBar(right: false)
        waitFor("swiping left comes forward again") { self.title.label == "Letters" }
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.4))
        edge.press(forDuration: 0.02, thenDragTo: edge.withOffset(CGVector(dx: 300, dy: 0)))
        XCTAssertTrue(app.textFields["find"].waitForExistence(timeout: 5), "pulling from the left edge shows all notes")
        sleep(1)
        shoot("sidebar")
        let list = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
        list.press(forDuration: 0.02, thenDragTo: list.withOffset(CGVector(dx: -250, dy: 0)))
        waitFor("dragging it left closes it") { !self.app.textFields["find"].exists }
        XCTAssertEqual(title.label, "Letters")
        app.buttons["Previous note"].tap()
        waitFor("the back button goes to the previous note") { self.title.label == "Third places" }
        shoot("back")
        swipeBar(right: false)
        waitFor("forward") { self.title.label == "Letters" }
        app.buttons["All notes"].tap()
        XCTAssertTrue(app.textFields["find"].waitForExistence(timeout: 5))
        sleep(1)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.4)).tap()
        waitFor("tapping beside the list closes it") { !self.app.textFields["find"].exists }
        XCTAssertEqual(title.label, "Letters")
        XCUIDevice.shared.press(.home)
        app.terminate()
        app.launchArguments = []
        app.launch()
        waitFor("reopens on the last note") { self.title.label == "Letters" }
    }

    func testFinderCreatesNotes() {
        app.buttons["All notes"].tap()
        let field = app.textFields["find"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Letters"].exists)
        shoot("finder")
        field.tap()
        field.typeText("Night walks")
        XCTAssertTrue(app.staticTexts["Create “Night walks”"].waitForExistence(timeout: 5))
        shoot("create")
        field.typeText("\n")
        waitFor("creates it") { self.title.label == "Night walks" }
        app.typeText("Streets sound different.")
        waitFor("typing goes under the title") { self.text == "# Night walks\n\nStreets sound different." }
    }

    func testTheListSaysHowItIsSorted() {
        app.buttons["All notes"].tap()
        let sort = app.buttons["sort"]
        XCTAssertTrue(sort.waitForExistence(timeout: 5))
        XCTAssertEqual(sort.label, "Sorted by last change")
        sort.tap()
        app.buttons["Date Created"].tap()
        waitFor("sorts by date created") { sort.label == "Sorted by date created" }
    }

    func testChoosingATopic() {
        open("Essay on lists")
        choose("Topic…")
        let field = app.textFields["topic"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["what is true of me"].exists, "topics say what they are for")
        XCTAssertFalse(app.staticTexts["No topic"].exists)
        sleep(1)
        shoot("topics")
        app.cells.staticTexts["notes"].tap()
        waitFor("the topic takes the place of the inbox tag") { self.text == "# Essay on lists\n\nWhy does a list calm me before I have done anything on it?\n\n#topic/notes" }
        choose("Topic…")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Small Things\n")
        waitFor("a new topic can be typed") { self.text.hasSuffix("#topic/small-things") }
    }

    /// The passage behind the first line is out of sight here. `scripts/phone-check.sh` output shows the file, which must still hold it.
    func testWritingInANoteWithPassagesKeepsThem() {
        open("Walking report")
        XCTAssertEqual(text, "# Walking report\n\nhttps://example.com/walking\n\nThey walk less now.\n\n#place/reading", "neither the passage nor its marks show")
        shoot("passages")
        tapBelowText()
        app.typeText(" And more.")
        waitFor("writing goes on") { self.text.hasPrefix("# Walking report\n\nhttps://example.com/walking\n\nThey walk less now. And more.") }
        app.buttons["Hide keyboard"].tap()
        sleep(2)
    }

    func testPlaces() {
        open("Letters")
        let before = text
        choose("Move to")
        let ideas = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ideas'")).firstMatch
        XCTAssertTrue(ideas.waitForExistence(timeout: 5))
        sleep(1)
        shoot("move")
        ideas.tap()
        waitFor("the note gets its place") { self.text == before.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n#place/ideas" + (before.hasSuffix("\n") ? "\n" : "") }
        tapBelowText()
        app.typeText(" More.")
        waitFor("writing goes on above the tag") { self.text.hasSuffix(" More.\n\n#place/ideas" + (before.hasSuffix("\n") ? "\n" : "")) }
        app.buttons["Hide keyboard"].tap()
        waitFor("the keyboard goes away") { self.app.buttons["All notes"].isHittable }
        app.buttons["All notes"].tap()
        let places = app.segmentedControls["places"]
        XCTAssertTrue(places.waitForExistence(timeout: 5))
        XCTAssertTrue(places.buttons["Journal"].isSelected, "the list still shows the journal")
        XCTAssertFalse(app.cells.staticTexts["Letters"].exists, "without the note that was moved")
        XCTAssertTrue(app.cells.staticTexts["Third places"].exists)
        places.buttons["Ideas"].tap()
        waitFor("the ideas are only that note") { self.app.cells.count == 1 && self.app.cells.staticTexts["Letters"].exists }
        sleep(1)
        shoot("places")
        XCTAssertEqual(places.buttons.allElementsBoundByIndex.map(\.label), ["Journal", "Reading", "Ideas", "Essays", "Lists"], "the five places")
        let field = app.textFields["find"]
        field.tap()
        field.typeText("Third")
        waitFor("a search looks in every place") { self.app.cells.staticTexts["Third places"].exists && !places.buttons["Ideas"].isSelected }
    }

    func testOneQuestionWhenStuck() {
        open("Letters")
        let before = text
        choose("Ask Me a Question")
        let question = app.buttons["question"]
        waitFor("the question shows") { question.exists && question.label == "Who were you writing to, before you decided it was nobody?" }
        XCTAssertEqual(text, before, "nothing is written in the note")
        sleep(1)
        shoot("asked")
        question.tap()
        waitFor("a tap closes it") { !question.exists }
    }

    /// Asks the real service, about the sample notes.
    func testAQuestionInTheSearch() {
        app.terminate()
        app.launchArguments = ["--reset", "--related"]
        app.launch()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap()
        let field = app.textFields["find"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("What do I notice when I walk?")
        XCTAssertTrue(app.staticTexts["May answer it, oldest first"].waitForExistence(timeout: 8), app.staticTexts["remark"].label)
        XCTAssertTrue(app.cells.staticTexts["Why I walk"].exists)
        sleep(1)
        shoot("answers")
        app.cells.staticTexts["Why I walk"].tap()
        waitFor("the note opens") { self.title.label == "Why I walk" }
        shoot("answer")
    }

    func testBacklinks() {
        let links = app.buttons["backlinks"]
        XCTAssertTrue(links.waitForExistence(timeout: 5))
        XCTAssertEqual(links.label, "1 note links here")
        shoot("backlinks")
        links.tap()
        waitFor("lists the note, then the note that links to it") { self.app.cells.allElementsBoundByIndex.map { $0.staticTexts.firstMatch.label } == ["Third places", "Quiet cafés"] }
        sleep(1)
        shoot("backlinks-list")
        app.cells.staticTexts["Quiet cafés"].tap()
        waitFor("opens it") { self.title.label == "Quiet cafés" }
        XCTAssertEqual(links.label, "1 note links here", "the two notes link to each other")
        sleep(1)
        shoot("backlink-opened")
        app.buttons["Previous note"].tap()
        waitFor("and back") { self.title.label == "Third places" && links.exists }
        open("Letters")
        XCTAssertFalse(links.exists, "nothing links to this one")
    }

    /// Double-taps a word on a line of the note, counted from its title.
    private func select(line: Int, x: CGFloat) {
        note.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: 28 + 23 * CGFloat(line))).doubleTap()
        XCTAssertTrue(app.buttons["Versions"].waitForExistence(timeout: 5), "selecting text shows what can be done to it")
    }

    func testTheButtonsAboveTheKeyboard() {
        open("Letters")
        tapBelowText()
        XCTAssertTrue(app.buttons["Link to a note"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Bold"].exists)
        XCTAssertFalse(app.buttons["Indent"].isEnabled, "nothing to indent outside a list")
        app.typeText("\n- one\ntwo")
        XCTAssertTrue(app.buttons["Indent"].isEnabled)
        app.buttons["Indent"].tap()
        waitFor("indents the item") { self.text.contains("- one\n    - two") }
        shoot("keys")
        app.buttons["Outdent"].tap()
        waitFor("and moves it back") { self.text.contains("- one\n- two") }
        app.buttons["Undo"].tap()
        waitFor("undoes that") { self.text.contains("- one\n    - two") }

        select(line: 2, x: 190) // "particular"
        XCTAssertFalse(app.buttons["Link to a note"].exists)
        shoot("keys-selected")
        app.buttons["Bold"].tap()
        waitFor("bold") { self.text.contains("To nobody in *particular*.") }
        app.buttons["Bold"].tap()
        waitFor("the word stays selected, so a second tap takes it away") { self.text.contains("To nobody in particular.") }
        app.buttons["Italic"].tap()
        waitFor("italic") { self.text.contains("To nobody in _particular_.") }
    }

    func testPlusStartsANoteNamedAfterItsFirstLine() {
        app.buttons["New note"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        shoot("new")
        app.typeText("Call the shop")
        waitFor("is named, with no tag") { self.title.label == "Call the shop" && self.text == "# Call the shop" }
    }

    func testTheLockScreenLinkOpensANewNote() {
        app.terminate()
        app.launchArguments = []
        app.open(URL(string: "offshoot://new")!)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText("From the lock screen")
        waitFor("starts a note") { self.text == "# From the lock screen" }
    }

    func testAnUnusedNewNoteLeavesNoTrace() {
        app.buttons["New note"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.buttons["Hide keyboard"].tap()
        swipeBar(right: true)
        waitFor("goes back") { self.title.label == "Third places" }
        app.buttons["All notes"].tap()
        XCTAssertTrue(app.staticTexts["Letters"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Untitled"].exists)
    }

    func testWritingListsAndLinks() {
        open("Letters")
        tapBelowText()
        app.typeText("\n- one\ntwo")
        waitFor("tapping below the text puts the caret at its end") { self.text.hasPrefix("# Letters\n\nTo nobody") }
        waitFor("Return continues a list") { self.text.contains("- one\n- two") }
        app.typeText("\n\n[[quiet")
        let choice = app.buttons["Quiet cafés"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        shoot("link")
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5))
        let (first, second) = (app.buttons["Third places"], app.buttons["Quiet cafés"])
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.frame.minX, second.frame.minX, "the notes are listed one below the other")
        XCTAssertNotEqual(first.frame.minY, second.frame.minY)
        XCTAssertLessThan(max(first.frame.maxY, second.frame.maxY), app.keyboards.firstMatch.frame.minY)
        shoot("links")
        app.typeText("quiet")
        choice.tap()
        waitFor("[[ links to a note") { self.text.contains("[[Quiet cafés]]") }
        shoot("writing")
    }

    func testDeletingALineRenumbersTheList() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("numbers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# Numbers\n\n1. One\n2. Two\n3. Three\n4. Four\n5. Five\n".write(to: folder.appendingPathComponent("Numbers.offshoot"), atomically: true, encoding: .utf8)
        app.terminate()
        app.launchArguments = ["-test-folder", folder.path]
        app.launch()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        open("Numbers")
        note.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 300, dy: 28 + 23 * 4)).tap() // the end of "3. Three"
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 9))
        waitFor("the lines after it follow on") { self.text.contains("1. One\n2. Two\n3. Four\n4. Five") }
        app.typeText("!")
        waitFor("the caret is at the end of the line above") { self.text.contains("2. Two!\n3. Four") }
    }

    func testTappingLinksOpensThem() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("links-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, words) in [("Other", "Nothing."), ("Links", "[[Other]] is a note\n\n[a page](https://example.com/a) has a name\n\nhttps://example.com/b has none")] {
            try "# \(name)\n\n\(words)\n".write(to: folder.appendingPathComponent(name + ".offshoot"), atomically: true, encoding: .utf8)
        }
        app.terminate()
        app.launchArguments = ["-test-folder", folder.path]
        app.launch()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        open("Links")
        /// Taps near the start of a line of the note, counted from its title.
        func tapLine(_ line: Int) { note.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 28 + 23 * CGFloat(line))).tap() }
        tapLine(2)
        waitFor("a note link opens the note") { self.title.label == "Other" }
        app.buttons["Previous note"].tap()
        waitFor("goes back") { self.title.label == "Links" }
        for (line, kind) in [(4, "named"), (6, "plain")] {
            tapLine(line)
            XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10), "a \(kind) website link opens the page")
            sleep(2)
            if line == 4 { shoot("page") }
            // The page belongs to Safari, where a tap on the button found by name does not arrive. A touch at its place does.
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 38, dy: 84)).tap()
            waitFor("closing it comes back to the note") { !self.app.webViews.firstMatch.exists && self.title.label == "Links" }
        }
    }

    func testTappingAWordPutsTheCaretThere() {
        open("Letters")
        // The first line under the title, near its right end.
        note.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 330, dy: 95)).tap()
        app.typeText("X")
        waitFor("types on the line tapped") { self.text.hasPrefix("# Letters\n\nTo nobody in particular") && self.text.contains("X") }
    }

    private func choose(_ action: String) {
        title.press(forDuration: 0.8)
        let item = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", action, action + ", ")).firstMatch // a second line is read after a comma
        XCTAssertTrue(item.waitForExistence(timeout: 5), action)
        item.tap()
    }

    func testEditingTheTitleLineRenamesTheNote() {
        open("Letters")
        note.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 300, dy: 28)).tap() // the end of the title
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText(" home")
        waitFor("the title is edited") { self.text.hasPrefix("# Letters home\n") }
        XCTAssertEqual(title.label, "Letters", "the name waits until the title line is left")
        app.buttons["Hide keyboard"].tap()
        waitFor("the note takes its new name") { self.title.label == "Letters home" }
        shoot("title")
    }

    func testAddingToTheChangeLog() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("log-\(UUID().uuidString)"), copies = folder.appendingPathComponent(".changelog/Games")
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        try "# Games\n\n- Cups\n- Foxes\n".write(to: copies.appendingPathComponent("2026-12-01 100000.000.txt"), atomically: true, encoding: .utf8)
        try "# Games\n\n- Cups\n- Harbour\n\n#place/lists\n".write(to: folder.appendingPathComponent("Games.offshoot"), atomically: true, encoding: .utf8)
        app.terminate()
        app.launchArguments = ["-test-folder", folder.path]
        app.launch()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        open("Games")
        choose("Add to Change Log")
        waitFor("the entry names what was added and removed, above the tags") { self.text.contains("    - Added: Harbour\n    - Removed: Foxes\n\n#place/lists") }
        shoot("log")
        choose("Add to Change Log")
        waitFor("a second time there is nothing to add") { self.app.buttons["question"].label == "Nothing has changed since the last entry" }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: copies.path).count, 2, "the note is kept for the next entry")
    }

    func testReadingASharedPageAndWritingAboutIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("read-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# Other\n\nWords.\n".write(to: folder.appendingPathComponent("Other.offshoot"), atomically: true, encoding: .utf8)
        app.terminate()
        app.launchArguments = ["-test-folder", folder.path]
        app.launch()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        app.open(URL(string: "offshoot://read?url=https://example.com/")!)
        let words = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'This domain'")).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 15), "the page opens")
        sleep(1) // the page is still sliding in
        words.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.15)).press(forDuration: 1.2)
        sleep(1)
        shoot("pressed")
        XCTAssertTrue(app.buttons["Highlight"].waitForExistence(timeout: 5), "selected words can be highlighted")
        shoot("picked")
        app.textViews["thought"].tap()
        app.typeText("I like how plain this is")
        shoot("thought")
        app.buttons["Add"].tap()
        sleep(1)
        shoot("marked")
        app.buttons["Close page"].tap()
        waitFor("the note about the page holds the thought") { self.title.label == "Example Domain" && self.text.contains("https://example.com/\n") && self.text.contains("I like how plain this is") }
        shoot("read")
        let file = try String(contentsOf: folder.appendingPathComponent("Example Domain.offshoot"), encoding: .utf8)
        XCTAssertTrue(file.contains("=== passages ===") && file.contains("#place/reading"), file)
        app.open(URL(string: "offshoot://read?url=https://example.com/")!)
        XCTAssertTrue(words.waitForExistence(timeout: 15))
        app.buttons["Close page"].tap()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".offshoot") }.count, 2, "sharing it again opens the same note")
    }

    func testSharingAPageFromSafari() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# Other\n\nWords.\n".write(to: folder.appendingPathComponent("Other.offshoot"), atomically: true, encoding: .utf8)
        app.terminate()
        app.launchArguments = ["-test-folder", folder.path]
        app.launch()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        safari.open(URL(string: "https://example.com/")!)
        XCTAssertTrue(safari.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'This domain'")).firstMatch.waitForExistence(timeout: 20))
        func shootScreen(_ name: String) { let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot) }
        shootScreen("safari")
        var share = safari.buttons["ShareButton"].firstMatch
        if !share.waitForExistence(timeout: 3) {
            let more = safari.buttons.matching(NSPredicate(format: "identifier CONTAINS[c] 'more' OR label CONTAINS[c] 'more'")).firstMatch
            if more.exists { more.tap() }
            share = safari.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Share'")).firstMatch
        }
        XCTAssertTrue(share.waitForExistence(timeout: 5), safari.debugDescription)
        share.tap()
        sleep(2)
        shootScreen("sheet")
        let offshoot = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Offshoot'")).firstMatch
        XCTAssertTrue(offshoot.waitForExistence(timeout: 8), "Offshoot is in the Share menu")
        offshoot.tap()
        sleep(3)
        shootScreen("shared")
        let opened = app.wait(for: .runningForeground, timeout: 3)
        if !opened { app.activate() }
        XCTAssertTrue(app.buttons["Close page"].waitForExistence(timeout: 15), "the page opens in Offshoot")
        shootScreen("arrived")
        XCTAssertTrue(opened, "Offshoot opens by itself")
    }

    func testTheMenuOnTheTitle() {
        open("Letters")
        choose("Rename…")
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.buttons["Clear text"].tap()
        field.typeText("Postcards")
        app.alerts.buttons["Rename"].tap()
        waitFor("renames the note and its heading") { self.title.label == "Postcards" && self.text.hasPrefix("# Postcards") }
        choose("Delete")
        shoot("delete")
        let delete = app.sheets.buttons["Delete"].exists ? app.sheets.buttons["Delete"] : app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        waitFor("deletes it and shows another note") { self.title.label != "Postcards" }
    }

    func testSharing() {
        choose("Share as Markdown…")
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 8))
        shoot("share")
    }

    func testOverflow() {
        choose("Overflow")
        XCTAssertTrue(app.navigationBars["Overflow"].waitForExistence(timeout: 5))
        shoot("overflow")
        let overflow = app.textViews.matching(NSPredicate(format: "value BEGINSWITH 'Parks'")).firstMatch
        XCTAssertTrue(overflow.exists)
        app.buttons["Move to Note"].tap()
        waitFor("moves the text back") { !overflow.exists }
    }

    /// The Mac and the simulator share a disk, so the test can stand in for the other device.
    func testChangesMadeElsewhereInASharedFolder() throws {
        app.terminate()
        let folder = URL(fileURLWithPath: "/tmp/offshoot-shared-test"), file = folder.appendingPathComponent("Shared.offshoot")
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# Shared\n\nFirst.".write(to: file, atomically: true, encoding: .utf8)
        app.launchArguments = ["-test-folder", folder.path]
        app.launch()
        waitFor("opens the folder") { self.title.label == "Shared" }
        try "# Shared\n\nFirst. Then the Mac.".write(to: file, atomically: true, encoding: .utf8)
        XCUIDevice.shared.press(.home)
        app.activate()
        waitFor("shows the other device's edit") { self.text == "# Shared\n\nFirst. Then the Mac." }
        tapBelowText()
        app.typeText(" Then the phone.")
        waitFor("saves to the folder") { (try? String(contentsOf: file, encoding: .utf8)) == "# Shared\n\nFirst. Then the Mac. Then the phone." }
    }

    func testPicturesPinsAndTags() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pictures")
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("media"), withIntermediateDirectories: true)
        let red = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 150)).image { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 300, height: 150)) }
        try red.pngData()!.write(to: folder.appendingPathComponent("media/red.png"))
        for (age, (name, words)) in [("Picture", "> ![](media/red.png)\n\nAfter."), ("Tagged", "#calm words"), ("Other", "Nothing.")].enumerated() {
            let file = folder.appendingPathComponent(name + ".offshoot")
            try "# \(name)\n\n\(words)".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600 * Double(age + 1))], ofItemAtPath: file.path)
        }
        app.launchArguments = ["-test-folder", folder.path]
        app.launch()
        waitFor("opens the newest note") { self.title.exists && self.title.label == "Picture" }
        waitFor("the picture is drawn") { self.redShare() > 0.05 }
        shoot("picture")

        open("Other")
        title.press(forDuration: 1)
        app.buttons["Pin to Top"].tap()
        waitFor("the pin is in the note") { self.text.hasSuffix("Nothing.\n\n#pinned") }
        app.buttons["All notes"].tap()
        XCTAssertTrue(app.staticTexts["Pinned"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.cells.firstMatch.staticTexts["Other"].exists, "the pinned note comes first")
        shoot("pinned")
        app.buttons["Close"].tap()

        open("Tagged")
        note.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 44, dy: 82)).tap()
        let field = app.textFields["find"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        waitFor("tapping a tag searches for it") { field.value as? String == "#calm" && self.app.cells.count == 1 }
        shoot("tag")
    }

    /// How much of the screen is pure red.
    private func redShare() -> Double {
        let image = app.screenshot().image.cgImage!, width = 60, height = 120
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            .draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let red = stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0] > 200 && pixels[$0 + 1] < 80 && pixels[$0 + 2] < 80 }.count
        return Double(red) / Double(width * height)
    }

    func testTheTypeSafeKeyCanBeEntered() {
        app.buttons["All notes"].tap()
        let folder = app.buttons["folder"]
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        folder.tap()
        app.buttons["TypeSafe API Key…"].tap()
        let alert = app.alerts["Your TypeSafe API key"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.secureTextFields.firstMatch.exists, "the key is hidden as it is typed")
        shoot("key")
        alert.buttons["Cancel"].tap()
        waitFor("Cancel goes back to the note") { !alert.exists }
    }

    func testChoosingAFolderFromTheNotesList() {
        app.buttons["All notes"].tap()
        let folder = app.buttons["folder"]
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        shoot("folder")
        folder.tap()
        app.buttons["Choose Notes Folder…"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 10) || app.navigationBars["FullDocumentManagerViewControllerNavigationBar"].exists, "the system folder picker opens")
        sleep(1)
        shoot("picker")
    }

    /// Holding a coordinated write makes the app wait to read that file, as it waits for a note that Dropbox has not downloaded.
    func testOpensWhileANoteIsStillDownloading() throws {
        app.terminate()
        let folder = URL(fileURLWithPath: "/tmp/offshoot-slow-test"), stuck = folder.appendingPathComponent("Stuck.offshoot")
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for number in 1...400 { try "# Note \(number)\n\nText.".write(to: folder.appendingPathComponent("Note \(number).offshoot"), atomically: true, encoding: .utf8) }
        try "".write(to: stuck, atomically: true, encoding: .utf8)
        let arrives = DispatchSemaphore(value: 0), isHeld = DispatchSemaphore(value: 0)
        defer { arrives.signal() }
        DispatchQueue.global().async {
            NSFileCoordinator().coordinate(writingItemAt: stuck, options: [], error: nil) { url in
                isHeld.signal()
                arrives.wait()
                try? Data("# Stuck\n\nArrived.".utf8).write(to: url)
            }
        }
        XCTAssertEqual(isHeld.wait(timeout: .now() + 5), .success)
        try "# Ready\n\nSee [[Stuck]].".write(to: folder.appendingPathComponent("Ready.offshoot"), atomically: true, encoding: .utf8)
        app.launchArguments = ["-test-folder", folder.path]
        app.launch()
        waitFor("opens without the note that is still downloading") { self.title.exists && self.title.label != "" }
        app.buttons["All notes"].tap()
        waitFor("says what is missing") { self.app.buttons["folder"].label.contains("loading 1 more") }
        shoot("loading")
        let field = app.textFields["find"]
        field.tap()
        field.typeText("Stuck")
        XCTAssertTrue(app.staticTexts["Open “Stuck”"].waitForExistence(timeout: 5), "a note that is not read yet is not offered as a new one")
        XCTAssertFalse(app.staticTexts["Create “Stuck”"].exists)
        field.typeText("\n")
        sleep(1)
        arrives.signal()
        waitFor("opens it when it arrives") { self.title.label == "Stuck" && self.text == "# Stuck\n\nArrived." }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Stuck 2.offshoot").path))
    }

    func testDraggingOnTheTextScrollsALongNote() throws {
        app.terminate()
        let folder = URL(fileURLWithPath: "/tmp/offshoot-scroll-test")
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let lines = (1...80).map { "Paragraph \($0) has enough words in it to fill more than one line on the phone." }.joined(separator: "\n\n")
        try "# Long\n\n\(lines)".write(to: folder.appendingPathComponent("Long.offshoot"), atomically: true, encoding: .utf8)
        app.launchArguments = ["-test-folder", folder.path]
        app.launch()
        waitFor("opens the note") { self.title.exists && self.title.label == "Long" }
        func drag(from: CGFloat, to: CGFloat) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: from)).press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: to)))
            sleep(1)
        }
        /// The text on screen, without the clock and the bar.
        func seen() -> Data {
            let image = app.screenshot().image.cgImage!, height = CGFloat(image.height)
            return UIImage(cgImage: image.cropping(to: CGRect(x: 0, y: height * 0.1, width: CGFloat(image.width), height: height * 0.3))!).pngData()!
        }
        let top = seen()
        drag(from: 0.7, to: 0.3)
        XCTAssertNotEqual(seen(), top, "scrolls while reading")
        shoot("scrolled")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.3)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        let typing = seen()
        drag(from: 0.45, to: 0.2)
        XCTAssertNotEqual(seen(), typing, "scrolls while writing")
    }

    private var versions: [String] { app.cells.allElementsBoundByIndex.map { $0.staticTexts.firstMatch.label } }
    private func closeVersions() {
        app.navigationBars.buttons.matching(NSPredicate(format: "label IN {'Done', 'done', 'checkmark'}")).firstMatch.tap()
        waitFor("the keyboard returns") { self.app.keyboards.firstMatch.exists }
        sleep(1)
    }

    /// Wherever the caret is put near the end of a long note, it shows above the keyboard, also while text is typed there.
    func testTheEndOfALongNoteShowsAboveTheKeyboard() throws {
        let folder = URL(fileURLWithPath: "/tmp/offshoot-end-test")
        let lines = (1...60).map { "Paragraph \($0) has enough words in it to fill more than one line on the phone." }.joined(separator: "\n\n")
        /// The bottom of the caret's line, found by the blue of the caret in a picture of the screen, or nil when no caret shows above the keyboard.
        func caret() -> CGFloat? {
            let keys = app.keyboards.firstMatch.frame.minY
            for _ in 0..<12 { // it blinks
                let image = app.screenshot().image.cgImage!, scale = CGFloat(image.width) / app.frame.width, wide = image.width, high = Int((keys - 56) * scale)
                var bytes = [UInt8](repeating: 0, count: wide * image.height * 4)
                CGContext(data: &bytes, width: wide, height: image.height, bitsPerComponent: 8, bytesPerRow: wide * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                    .draw(image, in: CGRect(x: 0, y: 0, width: wide, height: image.height))
                var run = [Int](repeating: 0, count: wide)
                for y in Int(60 * scale)..<high {
                    for x in 0..<wide {
                        let at = (y * wide + x) * 4
                        run[x] = bytes[at] < 90 && bytes[at + 2] > 190 ? run[x] + 1 : 0
                        if run[x] >= Int(14 * scale) { return CGFloat(y) / scale }
                    }
                }
                usleep(120_000)
            }
            return nil
        }
        for (name, end, height) in [("last line", "", 0.80), ("below the text", "", 0.88), ("above a tag", "\n\n#place/essays", 0.88)] {
            app.terminate()
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "# Long\n\n\(lines)\(end)".write(to: folder.appendingPathComponent("Long.offshoot"), atomically: true, encoding: .utf8)
            app.launchArguments = ["-test-folder", folder.path]
            app.launch()
            waitFor("opens the note") { self.title.exists && self.title.label == "Long" }
            for _ in 0..<14 { app.swipeUp(velocity: .fast) }
            sleep(1)
            shoot("end-\(name)-before")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: height)).tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), name)
            sleep(1)
            shoot("end-\(name)-tapped")
            let tapped = caret()
            app.typeText(" More words typed at the end of this note, enough of them for two more lines.\n\nAnd a new paragraph.")
            sleep(1)
            shoot("end-\(name)-typed")
            let typed = caret()
            print("CARET \(name): tapped \(String(describing: tapped)), typed \(String(describing: typed)), keyboard \(app.keyboards.firstMatch.frame.minY)")
            continueAfterFailure = true
            XCTAssertNotNil(tapped, "after a tap: \(name)")
            XCTAssertNotNil(typed, "after typing: \(name)")
        }
    }

    func testVersions() {
        open("Letters")
        tapBelowText()
        app.typeText("\nWalking calms")
        select(line: 4, x: 105) // "calms"
        app.buttons["Versions"].tap()
        XCTAssertTrue(app.staticTexts["New version"].waitForExistence(timeout: 5))
        XCTAssertEqual(versions, ["calms", "New version"])
        app.staticTexts["New version"].tap()
        XCTAssertTrue(app.buttons["Finish new version"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("version-start")
        app.typeText("soothes me")
        waitFor("a new version is written in the note") { self.text.hasSuffix("Walking soothes me") }
        shoot("version-writing")
        app.buttons["Finish new version"].tap() // the caret is in text with versions now, so they can be listed without selecting it
        app.buttons["Versions"].tap()
        waitFor("both wordings are listed") { self.versions == ["calms", "soothes me", "New version"] }
        sleep(1)
        shoot("versions")
        XCTAssertLessThan(note.frame.minY + 120, app.navigationBars.firstMatch.frame.minY, "the note stays in sight above the versions")
        app.cells.staticTexts["calms"].tap()
        waitFor("tapping a version shows it") { self.text.hasSuffix("Walking calms") }
        app.staticTexts["New version"].tap()
        XCTAssertTrue(app.buttons["Cancel new version"].waitForExistence(timeout: 5))
        sleep(1)
        app.typeText("bores")
        app.buttons["Cancel new version"].tap()
        waitFor("cancelling goes back") { self.text.hasSuffix("Walking calms") }
        app.buttons["Versions"].tap()
        waitFor("and keeps nothing") { self.versions == ["calms", "soothes me", "New version"] }
        closeVersions()
        app.buttons["Fade or bring back"].tap()
        shoot("faded")
    }

    /// What Manan reported: with a word selected, the list showed the first word of the line.
    func testVersionsAreOfTheWordSelected() {
        open("Letters")
        note.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 190, dy: 82)).doubleTap() // "particular"
        sleep(1)
        app.buttons["Versions"].tap()
        XCTAssertTrue(app.staticTexts["New version"].waitForExistence(timeout: 5))
        XCTAssertEqual(versions.first, "particular")
        app.segmentedControls.buttons["Sentence"].tap()
        XCTAssertEqual(versions.first, "To nobody in particular.")
        app.segmentedControls.buttons["Word"].tap()
        XCTAssertEqual(versions.first, "particular")
        // Part of a sentence is changed without typing the rest again.
        app.segmentedControls.buttons["Sentence"].tap()
        app.staticTexts["New version"].tap()
        XCTAssertTrue(app.buttons["Finish new version"].waitForExistence(timeout: 5))
        sleep(1)
        app.typeText(" Or somebody.\n")
        waitFor("Return finishes it") { self.text == "# Letters\n\nTo nobody in particular. Or somebody.\n" && !self.app.buttons["Finish new version"].exists }
    }

    /// Typing over several list items must keep the wording they had.
    func testANewVersionOfListItemsKeepsTheOriginal() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("list-versions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Plan.offshoot")
        try "# Plan\n\n- One\n- Two\n\nAfter.\n".write(to: file, atomically: true, encoding: .utf8)
        app.terminate()
        app.launchArguments = ["-test-folder", folder.path]
        app.launch()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        open("Plan")
        tapBelowText()
        XCTAssertTrue(app.buttons["Link to a note"].waitForExistence(timeout: 5))
        sleep(1)
        // The simulator sometimes drops the Shift key, so this tries again until text is selected.
        for _ in 0..<6 where !app.buttons["Versions"].exists {
            app.typeKey(.upArrow, modifierFlags: .command)
            for _ in 0..<2 { app.typeKey(.downArrow, modifierFlags: []) }
            for _ in 0..<2 { app.typeKey(.downArrow, modifierFlags: .shift); usleep(300_000) }
            _ = app.buttons["Versions"].waitForExistence(timeout: 2)
        }
        XCTAssertTrue(app.buttons["Versions"].exists, "the two items are selected")
        app.buttons["Versions"].tap()
        XCTAssertTrue(app.staticTexts["New version"].waitForExistence(timeout: 5))
        XCTAssertEqual(versions.first, "- One - Two") // the list shows line breaks as spaces
        app.staticTexts["New version"].tap()
        XCTAssertTrue(app.buttons["Finish new version"].waitForExistence(timeout: 5))
        sleep(1)
        app.typeKey(.upArrow, modifierFlags: .shift)
        usleep(500_000)
        app.typeKey(.leftArrow, modifierFlags: [.command, .shift])
        usleep(500_000)
        shoot("list-version-selected")
        app.typeText("Short")
        waitFor("the new version replaces the items") { self.text == "# Plan\n\nShort\n\nAfter.\n" }
        waitFor("the original is kept in the file") { (try? String(contentsOf: file, encoding: .utf8))?.contains("{=- One\n- Two|*Short=}") == true }
    }

    /// Uses the real service, on the made-up notes.
    /// The points of an essay are written on the Mac. The iPhone shows only the draft and must not lose them.
    func testEditingADraftKeepsItsPoints() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("points-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Craft.offshoot")
        let points = "\n\n=== overflow ===\n\n\n=== points ===\n{@1:- I never do that@}\n- What do I make?"
        try ("# Craft\n\n{@1:I kept the joy.@}\n\n#place/essays" + points).write(to: file, atomically: true, encoding: .utf8)
        app.terminate()
        app.launchArguments = ["-test-folder", folder.path]
        app.launch()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        open("Craft")
        waitFor("only the draft is shown") { self.text == "# Craft\n\nI kept the joy.\n\n#place/essays" }
        tapBelowText()
        XCTAssertTrue(app.buttons["Link to a note"].waitForExistence(timeout: 5))
        sleep(1)
        app.typeText(" Always.") // a tap below the text puts the caret at the end of the writing, above the tag
        waitFor("the paragraph changes and stays tied to its point") {
            (try? String(contentsOf: file, encoding: .utf8)) == "# Craft\n\n{@1:I kept the joy. Always.@}\n\n#place/essays" + points
        }
    }

    func testRelatedNotesAreListedBelowTheMatches() {
        app.terminate()
        app.launchArguments = ["--reset", "--related"]
        app.launch()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap()
        let field = app.textFields["find"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("typography")
        XCTAssertTrue(app.staticTexts["Related"].waitForExistence(timeout: 5), app.staticTexts["remark"].label)
        shoot("related")
        XCTAssertFalse(app.staticTexts["Letters"].exists)
        app.staticTexts["Fonts I like"].tap()
        waitFor("a related note opens") { self.title.label == "Fonts I like" }
    }

    /// Notes keep arriving while the folder loads or syncs. A tap on the list must still open the note.
    func testTappingANoteWhileNotesArrive() throws {
        app.terminate()
        let folder = URL(fileURLWithPath: "/tmp/offshoot-arriving-test")
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# Newest\n\nText.".write(to: folder.appendingPathComponent("Newest.offshoot"), atomically: true, encoding: .utf8)
        try "# Idea\n\nText.".write(to: folder.appendingPathComponent("Idea.offshoot"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: folder.appendingPathComponent("Idea.offshoot").path)
        app.launchArguments = ["-test-folder", folder.path]
        app.launch()
        waitFor("opens") { self.title.exists && self.title.label == "Newest" }
        app.buttons["All notes"].tap()
        let row = app.staticTexts["Idea"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let isDone = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            for number in 1...12 {
                try? "# Arrived \(number)\n\nText.".write(to: folder.appendingPathComponent("Arrived \(number).offshoot"), atomically: true, encoding: .utf8)
                if isDone.wait(timeout: .now() + 0.8) == .success { return }
            }
        }
        row.press(forDuration: 2.5)
        isDone.signal()
        waitFor("opens the note") { self.title.exists && self.title.label == "Idea" }
    }
}
