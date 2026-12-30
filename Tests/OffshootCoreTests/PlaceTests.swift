import XCTest
@testable import OffshootCore

/// Every note is in one of four places. The tag that says so is the app's, so it stays out of the writer's way.
final class PlaceTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-place-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func store(_ notes: [String: String]) throws -> NoteStore {
        for (name, text) in notes { try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        return try NoteStore(folder: folder)
    }

    func testANoteWithoutATagIsInTheJournal() {
        XCTAssertEqual(Place.of("# A\n\nwords #topic/self"), .journal)
        XCTAssertEqual(Place.of("# A\n\n#topic/self #place/ideas"), .ideas)
        XCTAssertEqual(Place.of("# A\n\n#place/essays"), .essays)
        XCTAssertEqual(Place.of("# A\n\n#Place/Lists"), .lists)
        for text in ["`#place/ideas`", "x#place/ideas", "#place/attic", "#place/ideas/old"] { XCTAssertEqual(Place.of(text), .journal, text) }
    }

    func testMovingReplacesTheTagAndNothingElse() {
        XCTAssertEqual(Place.ideas.set(in: "# A\n\nwords"), "# A\n\nwords\n\n#place/ideas")
        XCTAssertEqual(Place.ideas.set(in: "# A\n\nwords\n\n---\ntags: #topic/self\n"), "# A\n\nwords\n\n---\ntags: #topic/self #place/ideas\n")
        XCTAssertEqual(Place.lists.set(in: "# A\n\n#topic/self #place/ideas"), "# A\n\n#topic/self #place/lists")
        XCTAssertEqual(Place.lists.set(in: "# A\n\n#place/essays #place/ideas"), "# A\n\n#place/lists")
        XCTAssertEqual(Place.journal.set(in: "# A\n\nwords\n\n#place/ideas"), "# A\n\nwords")
        XCTAssertEqual(Place.journal.set(in: "# A\n\nwords"), "# A\n\nwords")
    }

    func testMovingThereAndBackLeavesTheTextAsItWas() {
        for text in ["# A\n\nwords", "# A\n\nwords\n", "# A\n\nwords\n\n---\ntags: #topic/self\n", "# A\n\n#topic/self", "---\ntags: #pinned\n---\n\n# A\n\nwords"] {
            XCTAssertEqual(Place.journal.set(in: Place.ideas.set(in: text)), text)
        }
    }

    func testAMoveKeepsTheDateAndIsSaved() throws {
        var store = try store(["A.offshoot": "# A\n\nwords"])
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: folder.appendingPathComponent("A.offshoot").path)
        store = try NoteStore(folder: folder)
        XCTAssertEqual(try store.move("A.offshoot", to: .ideas), "A.offshoot")
        try store.save()
        let again = try NoteStore(folder: folder)
        XCTAssertEqual(again.note("A.offshoot")?.place, .ideas)
        XCTAssertEqual(again.note("A.offshoot")?.modified, Date(timeIntervalSince1970: 1_600_000_000))
    }

    func testUndoingWritingDoesNotMoveTheNoteBack() throws {
        let store = try store(["A.offshoot": "# A\n\nwords"])
        _ = try store.type("A.offshoot", replacing: NSRange(location: 10, length: 0), with: " more")
        _ = try store.move("A.offshoot", to: .ideas)
        _ = try store.undo("A.offshoot")
        XCTAssertEqual(store.note("A.offshoot")?.text, "# A\n\nwords\n\n#place/ideas")
    }

    func testAMoveKeepsFadedTextAndVersions() throws {
        let text = "# A\n\nOne {~faded~} and {=*two|three=}."
        let store = try store(["A.offshoot": text])
        _ = try store.move("A.offshoot", to: .ideas)
        _ = try store.move("A.offshoot", to: .journal)
        try store.save()
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("A.offshoot"), encoding: .utf8), text)
    }

    func testAPlaceListsItsNotesPinnedOnesFirst() throws {
        let store = try store(["202001010000 Old.md": "# Old\n\n#pinned #place/ideas", "202101010000 Mid.md": "# Mid\n\n#place/ideas", "202201010000 New.md": "# New"])
        XCTAssertEqual(store.listed(in: .ideas, order: .created).map(\.title), ["Old", "Mid"])
        XCTAssertEqual(store.listed(in: .journal, order: .created).map(\.title), ["New"])
        XCTAssertEqual(store.listed(in: .essays, order: .created).map(\.title), [])
    }

    func testTheTagIsNotFoundAsAWord() throws {
        let store = try store(["A.md": "# A\n\n#place/ideas", "B.md": "# B\n\nI have ideas"])
        XCTAssertEqual(store.find("ideas", order: .created).map(\.title), ["B"])
        XCTAssertEqual(store.find("#place/ideas", order: .created).map(\.title), ["A"])
        XCTAssertEqual(store.note("A.md")?.preview, "")
        XCTAssertEqual(Related.passages(of: [store.note("A.md")!]).first?.tags, "")
    }

    func testNewNotes() throws {
        let store = try store([:])
        XCTAssertEqual(store.createDraft().place, .journal)
        let idea = store.createDraft(in: .ideas)
        XCTAssertEqual(idea.place, .ideas)
        XCTAssertTrue(idea.isEmptyDraft)
        let named = try store.create(title: "Tools", in: .ideas)
        XCTAssertEqual(named.place, .ideas)
        XCTAssertEqual(try store.create(title: "Loose").text, "# Loose\n\n")
        for note in [idea, named] { XCTAssertFalse((note.text as NSString).substring(from: Markdown.bodyStart(of: note.text)).hasPrefix("#"), note.text) }
    }

    func testAnUntitledNoteCanBeMoved() throws {
        let store = try store([:]), draft = store.createDraft()
        _ = try store.move(draft.file, to: .ideas)
        let moved = try XCTUnwrap(store.note(draft.file))
        XCTAssertEqual(moved.text, "# \n\n#place/ideas")
        XCTAssertTrue(moved.isEmptyDraft, "nothing was written in it")
        XCTAssertEqual(Markdown.bodyStart(of: moved.text), 2, "its title comes first")
    }

    func testWritingInAnEmptyNoteThatWasMovedGoesUnderItsTitle() throws {
        let store = try store([:]), note = try store.create(title: "Fresh"), before = note.text
        let file = try store.move(note.file, to: .ideas), text = try XCTUnwrap(store.note(file)).text as NSString
        XCTAssertEqual(text.replacingCharacters(in: NSRange(location: Place.writingEnd(of: text as String), length: 0), with: "words"), "# Fresh\n\nwords\n\n#place/ideas")
        XCTAssertEqual(store.note(try store.move(file, to: .journal))?.text, before)
    }

    func testWritingGoesOnAboveThePlace() {
        func end(_ text: String) -> String { let ns = NSMutableString(string: text); ns.insert("|", at: Place.writingEnd(of: text)); return ns as String }
        XCTAssertEqual(end("# A\n\nwords\n\n#place/ideas"), "# A\n\nwords|\n\n#place/ideas")
        XCTAssertEqual(end("# A\n\nwords\n\n---\ntags: #topic/self #place/ideas\n"), "# A\n\nwords|\n\n---\ntags: #topic/self #place/ideas\n")
        XCTAssertEqual(end("# A\n\n\n\n#place/ideas"), "# A\n\n|\n\n#place/ideas")
        XCTAssertEqual(end("# A\n\n#place/ideas"), "# A|\n\n#place/ideas")
        XCTAssertEqual(end("# A\n\nwords\n\n#topic/self"), "# A\n\nwords\n\n#topic/self|", "only the app's own tag moves it")
        XCTAssertEqual(end("# A\n\nSee #place/ideas here"), "# A\n\nSee #place/ideas here|")
    }

    func testWhatTheListShowsIsKept() {
        for place in Place.allCases { XCTAssertEqual(Place.shown(place.rawValue), place) }
        XCTAssertEqual(Place.shown(nil), .journal, "at first")
        XCTAssertEqual(Place.shown("elsewhere"), .journal)
        XCTAssertEqual(Place.shown("all"), .journal, "the iPhone kept this for the notes of every place, which it no longer lists")
    }
}
