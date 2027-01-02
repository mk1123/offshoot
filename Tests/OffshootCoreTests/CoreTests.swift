import XCTest
@testable import OffshootCore

final class CoreTests: XCTestCase {
    private var folder: URL!
    private var store: NoteStore!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try file("202401010900 Running shoes.md", "---\nuid: [[202401010900]]\ntags: #gear\n---\n\n# Running shoes\n\nBought in May.")
        try file("202402020900 Diary.md", "# Diary\n\nWent running. See [[202401010900]] and [[Loose note]]. #journal")
        try file("Loose note.txt", "No ID here. #journal #work")
        try open()
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func open() throws { store = try NoteStore(folder: folder, now: { Date(timeIntervalSince1970: 1_800_000_000) }) }
    private func file(_ name: String, _ text: String) throws { try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
    private func disk(_ name: String) -> String? { try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) }
    private var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
    private func titles(_ query: String) -> [String] { store.find(query, order: .created).map(\.title) }

    // MARK: Search

    func testWordsMustAllMatchAndNewestIDComesFirst() {
        XCTAssertEqual(titles(""), ["Loose note", "Diary", "Running shoes"])
        XCTAssertEqual(titles("RUNNING"), ["Diary", "Running shoes"])
        XCTAssertEqual(titles("running may"), ["Running shoes"])
    }

    func testGoingToANotePutsTitlesFirstAndThenTheNotesVisitedLast() {
        func going(_ query: String, _ recent: [String] = []) -> [String] { store.going(to: query, recent: recent).map(\.title) }
        XCTAssertEqual(going("running", ["202402020900 Diary.md"]), ["Running shoes", "Diary"], "a title comes before a note that only mentions it")
        XCTAssertEqual(going("shoes run"), ["Running shoes"])
        XCTAssertEqual(going("#journal", ["Loose note.txt"]).first, "Loose note")
        XCTAssertEqual(going("#journal", ["202402020900 Diary.md"]).first, "Diary")
        XCTAssertEqual(going("nonsense"), [])
    }

    func testOperators() {
        XCTAssertEqual(titles("#journal NOT #work"), ["Diary"])
        XCTAssertEqual(titles("#journal !#work"), ["Diary"])
        XCTAssertEqual(titles("(may OR #work)"), ["Loose note", "Running shoes"])
        XCTAssertEqual(titles("running (may OR went) !#gear"), ["Diary"])
        XCTAssertEqual(titles("\"went running\""), ["Diary"])
    }

    func testHalfTypedSearchesStillWork() {
        for query in ["running OR", "running AND", "running NOT", "running (", "running )", "running !"] {
            XCTAssertEqual(titles(query), ["Diary", "Running shoes"], query)
        }
        XCTAssertEqual(titles("\"went run"), ["Diary"])
    }

    func testSearchingForAnIDShowsTheNoteAndItsBacklinks() {
        let results = store.find("202401010900", order: .created)
        XCTAssertEqual(results.map(\.title), ["Diary", "Running shoes"])
        XCTAssertEqual(store.best(for: "202401010900", in: results)?.title, "Running shoes")
    }

    func testTagSearchesAreNotTitles() {
        XCTAssertTrue(Search.couldBeTitle("Why I run"))
        for query in ["#journal", "a #b", "x OR y", "\"x\"", "202401010900", " "] { XCTAssertFalse(Search.couldBeTitle(query), query) }
    }

    // MARK: Links

    func testLinksResolveByIDThenName() {
        XCTAssertEqual(store.resolve("202401010900")?.title, "Running shoes")
        XCTAssertEqual(store.resolve("202401010900 An old title")?.title, "Running shoes")
        XCTAssertEqual(store.resolve("loose note")?.file, "Loose note.txt")
        XCTAssertNil(store.resolve("209901010900"))
    }

    func testUnfinishedLink() {
        XCTAssertEqual(Links.unfinished(caret: 7, in: "see [[Fe")?.query, "F")
        XCTAssertNil(Links.unfinished(caret: 10, in: "see [[Fe]] x"))
    }

    func testChoicesOfferTitlesThenCreateThenMentions() {
        XCTAssertEqual(store.choices(for: "running", excluding: nil).map { if case .note(_, let title, _) = $0 { title } else { "create" } },
                       ["Running shoes", "create", "Diary"])
    }

    // MARK: Editing

    func testOpeningNotesWritesNothing() throws {
        let before = try files.map { try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent($0).path)[.modificationDate] as! Date }
        store.reload()
        try store.save()
        let after = try files.map { try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent($0).path)[.modificationDate] as! Date }
        XCTAssertEqual(before, after)
    }

    func testSavingKeepsTheCreationDateAndExtendedAttributes() throws {
        let url = folder.appendingPathComponent("202402020900 Diary.md")
        let old = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.creationDate: old], ofItemAtPath: url.path)
        XCTAssertEqual(setxattr(url.path, "test.tag", "x", 1, 0, 0), 0)
        store.reload()
        try store.update("202402020900 Diary.md", text: "# Diary\n\nChanged")
        try store.save()
        XCTAssertEqual(disk("202402020900 Diary.md"), "# Diary\n\nChanged")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.creationDate] as? Date, old)
        XCTAssertEqual(getxattr(url.path, "test.tag", nil, 0, 0, 0), 1)
        XCTAssertEqual(files.count, 3)
    }

    func testCreatedNotesAreNamedAfterTheirTitle() throws {
        let first = try store.create(title: "A/B: test")
        XCTAssertEqual(first.file, "A-B- test.offshoot")
        XCTAssertEqual(disk(first.file), "# A/B: test\n\n")
        XCTAssertEqual(try store.create(title: "A/B: test").file, "A-B- test 2.offshoot")
        XCTAssertEqual(store.linkTarget(for: first), "A-B- test")
    }

    func testLinksUseTheTitleUnlessAnotherNoteHasIt() throws {
        XCTAssertEqual(store.linkTarget(for: store.resolve("202401010900")!), "Running shoes")
        try file("Running shoes.md", "Another")
        store.reload()
        let old = store.resolve("202401010900")!
        XCTAssertEqual(store.resolve(store.linkTarget(for: old))?.file, old.file)
        XCTAssertEqual(store.resolve("Running shoes")?.file, "Running shoes.md")
    }

    func testLinkSearchFindsLinksByIDAndByTitle() throws {
        try file("New.md", "[[Running shoes]]")
        store.reload()
        XCTAssertEqual(Set(titles("[[Running shoes]]")), ["New", "Diary", "Running shoes"])
    }

    func testRenamingANoteWithAnIDUpdatesTitleLinksAndKeepsIDLinks() throws {
        try file("New.md", "[[running shoes]] [[202401010900]]")
        store.reload()
        _ = try store.rename("202401010900 Running shoes.md", to: "Trail shoes")
        XCTAssertEqual(store.note("New.md")?.text, "[[Trail shoes]] [[202401010900]]")
    }

    func testRenameKeepsTheIDSoLinksStillWork() throws {
        let new = try store.rename("202401010900 Running shoes.md", to: "Trail shoes")
        try store.save()
        XCTAssertEqual(new, "202401010900 Trail shoes.md")
        XCTAssertTrue(disk(new!)!.contains("# Trail shoes"))
        XCTAssertEqual(store.resolve("202401010900")?.title, "Trail shoes")
        XCTAssertFalse(files.contains("202401010900 Running shoes.md"))
    }

    func testRenamingANoteWithoutAnIDUpdatesLinksToIt() throws {
        _ = try store.rename("Loose note.txt", to: "Tight note")
        try store.save()
        XCTAssertTrue(disk("202402020900 Diary.md")!.contains("[[Tight note]]"))
    }

    func testEditingAHeadingNeverRenamesAnExistingNote() throws {
        try store.update("202402020900 Diary.md", text: "# Something else\n\nBody")
        XCTAssertNil(try store.settleDraftName("202402020900 Diary.md"))
    }

    func testANoteTakesItsNameFromItsEditedTitleLine() throws {
        try store.update("Loose note.txt", text: "# Tight note\n\nBody")
        XCTAssertEqual(try store.followHeading("Loose note.txt"), "Tight note.txt")
        XCTAssertEqual(store.note("202402020900 Diary.md")?.text.contains("[[Tight note]]"), true)
        try store.update("202401010900 Running shoes.md", text: "# 202401010900 Trail shoes\n")
        XCTAssertEqual(try store.followHeading("202401010900 Running shoes.md"), "202401010900 Trail shoes.md")
        try store.update("Tight note.txt", text: "# \n\nBody")
        XCTAssertNil(try store.followHeading("Tight note.txt"), "an empty title keeps the old name")
    }

    func testDraftIsNamedAfterItsHeading() throws {
        let draft = store.createDraft()
        try store.save()
        XCTAssertEqual(files.count, 3)
        try store.update("Loose note.txt", text: "See [[\(store.linkTarget(for: draft))]]")
        try store.update(draft.file, text: draft.text + "A new thought")
        let file = try XCTUnwrap(store.settleDraftName(draft.file))
        try store.save()
        XCTAssertEqual(file, "A new thought.offshoot")
        XCTAssertNotNil(disk(file))
        XCTAssertEqual(disk("Loose note.txt"), "See [[A new thought]]")
    }

    func testUnusedDraftLeavesNoTrace() throws {
        let draft = store.createDraft()
        try store.update("Loose note.txt", text: "A thought [[\(store.linkTarget(for: draft))]] goes on")
        XCTAssertTrue(store.discardUnusedDraft(draft.file))
        XCTAssertEqual(store.note("Loose note.txt")?.text, "A thought goes on")
        XCTAssertFalse(store.discardUnusedDraft("Loose note.txt"))
    }

    // MARK: The new file type

    func testAddingAVersionTurnsAMarkdownNoteIntoTheNewType() throws {
        let (file, _) = try store.perform(.addVersion(part: .body, range: NSRange(location: 0, length: 2), text: "Some"), on: "Loose note.txt", by: .me)
        try store.save()
        XCTAssertEqual(file, "Loose note.offshoot")
        XCTAssertEqual(disk(file), "{=*No|Some=} ID here. #journal #work")
        XCTAssertNil(disk("Loose note.txt"))
        XCTAssertEqual(store.resolve("Loose note")?.file, file)
        try open()
        XCTAssertEqual(store.note(file)?.page.body.versions(of: 0).map(\.content.text), ["No", "Some"])
    }

    func testMarkdownNotesWithMarksInThemStayAsTheyAre() throws {
        try file("Marks.md", "a {~b~} {=*c|d=}")
        store.reload()
        try store.update("Marks.md", text: "a {~b~} {=*c|d=}!")
        try store.save()
        XCTAssertEqual(disk("Marks.md"), "a {~b~} {=*c|d=}!")
    }

    func testVersionsAndOverflowAreSearchedAndRelinked() throws {
        try file("Idea.offshoot", "I {=*like|adore [[Loose note]]=} it.\n\n=== overflow ===\nSee [[loose note]]. Walrus.")
        store.reload()
        XCTAssertEqual(titles("adore"), ["Idea"])
        XCTAssertEqual(titles("walrus"), ["Idea"])
        _ = try store.rename("Loose note.txt", to: "Tight note")
        try store.save()
        XCTAssertEqual(disk("Idea.offshoot"), "I {=*like|adore [[Tight note]]=} it.\n\n=== overflow ===\nSee [[Tight note]]. Walrus.")
    }

    func testANewNoteNeverTakesTheNameOfAMarkdownNote() throws {
        XCTAssertEqual(try store.create(title: "Loose note").file, "Loose note 2.offshoot")
    }

    func testUndoTakesBackAWordOfTypingAndThenACommand() throws {
        try file("Idea.offshoot", "One two.")
        store.reload()
        let idea = "Idea.offshoot"
        let start = store.note(idea)!.page
        _ = try store.perform(.ghost(part: .body, range: NSRange(location: 0, length: 3)), on: idea, by: .me)
        let ghosted = store.note(idea)!.page
        for (offset, letter) in ["a", "b", "c"].enumerated() {
            _ = try store.type(idea, replacing: NSRange(location: 8 + offset, length: 0), with: letter)
        }
        let typed = store.note(idea)!.page
        XCTAssertEqual(try store.undo(idea)?.range, NSRange(location: 8, length: 0))
        XCTAssertEqual(store.note(idea)?.page, ghosted)
        _ = try store.undo(idea)
        XCTAssertEqual(store.note(idea)?.page, start)
        XCTAssertNil(try store.undo(idea))
        _ = try store.redo(idea)
        _ = try store.redo(idea)
        XCTAssertEqual(store.note(idea)?.page, typed)
        XCTAssertFalse(store.canRedo(idea))
    }

    func testUndoBringsBackADeletedPassageWithItsVersions() throws {
        try file("Idea.offshoot", "I {=*like|adore=} it.")
        store.reload()
        let before = store.note("Idea.offshoot")!.page
        _ = try store.type("Idea.offshoot", replacing: NSRange(location: 0, length: 7), with: "")
        XCTAssertTrue(store.note("Idea.offshoot")!.page.body.spans.isEmpty)
        _ = try store.undo("Idea.offshoot")
        XCTAssertEqual(store.note("Idea.offshoot")?.page, before)
    }

    func testUndoAfterARenameKeepsTheNewLinks() throws {
        try file("Idea.offshoot", "See [[Loose note]].")
        store.reload()
        _ = try store.type("Idea.offshoot", replacing: NSRange(location: 19, length: 0), with: "!")
        _ = try store.rename("Loose note.txt", to: "Tight note")
        _ = try store.undo("Idea.offshoot")
        XCTAssertEqual(store.note("Idea.offshoot")?.text, "See [[Tight note]].")
    }

    func testASessionInTheListIsOneStepAndCanBeCancelled() throws {
        try file("Idea.md", "I like it.")
        store.reload()
        let start = store.note("Idea.md")!.page
        func session(_ id: Int) throws -> String {
            var file = try store.perform(.addVersion(part: .body, range: NSRange(location: 2, length: 4), text: "a"), on: "Idea.md", by: .me, session: id).file
            file = try store.perform(.showVersion(part: .body, passage: 0, version: 1), on: file, by: .me, session: id).file
            return try store.perform(.editVersion(part: .body, passage: 0, version: 1, text: "adore"), on: file, by: .me, session: id).file
        }
        var idea = try session(1)
        XCTAssertEqual(idea, "Idea.offshoot")
        XCTAssertEqual(store.note(idea)?.text, "I adore it.")
        idea = try store.cancel(1, on: idea)
        XCTAssertEqual(idea, "Idea.md")
        XCTAssertEqual(store.note(idea)?.page, start)
        XCTAssertFalse(store.canUndo(idea))
        idea = try session(2)
        store.end(2, on: idea)
        idea = try store.undo(idea)!.file
        XCTAssertEqual(idea, "Idea.md")
        XCTAssertEqual(store.note(idea)?.page, start)
        try store.save()
        XCTAssertEqual(disk("Idea.md"), "I like it.")
        XCTAssertNil(disk("Idea.offshoot"))
    }

    func testCopiedTextKeepsItsVersions() throws {
        try file("Idea.offshoot", "I {=*like|adore=} it. ")
        store.reload()
        let page = store.note("Idea.offshoot")!.page
        _ = try store.paste(page.body, into: "Idea.offshoot", part: .body, replacing: NSRange(location: 11, length: 0))
        try store.save()
        XCTAssertEqual(disk("Idea.offshoot"), "I {=*like|adore=} it. I {=*like|adore=} it. ")
    }

    func testTextBroughtBackDoesNotRunIntoItsNeighbours() throws {
        try file("Idea.offshoot", "One two.\n\n=== overflow ===\nExtra words.")
        store.reload()
        _ = try store.perform(.bringBack(range: NSRange(location: 0, length: 12), to: 8), on: "Idea.offshoot", by: .me)
        XCTAssertEqual(store.note("Idea.offshoot")?.text, "One two. Extra words.")
    }

    func testDeletingTheTextOfAPassageDropsItOnceTheCaretLeaves() throws {
        try file("Idea.offshoot", "I {=*like|adore=} it.")
        store.reload()
        let page = store.note("Idea.offshoot")!.page
        _ = try store.type("Idea.offshoot", replacing: NSRange(location: 2, length: 4), with: "")
        _ = try store.tidy("Idea.offshoot", part: .body, caret: 2)
        XCTAssertEqual(store.note("Idea.offshoot")?.page.body.spans.count, 1)
        _ = try store.tidy("Idea.offshoot", part: .body, caret: 0)
        XCTAssertEqual(store.note("Idea.offshoot")?.page.body.spans.count, 0)
        _ = try store.undo("Idea.offshoot")
        XCTAssertEqual(store.note("Idea.offshoot")?.page, page)
    }

    func testExportedMarkdownHasOnlyWhatIsShowing() throws {
        try file("Idea.offshoot", "I {=*like|adore=} it. {~Maybe.~}\n\n=== overflow ===\nCut.")
        store.reload()
        XCTAssertEqual(store.markdown("Idea.offshoot"), "I like it.")
    }

    // MARK: Other programs

    func testReadsAChangeMadeByAnotherProgram() throws {
        try file("Loose note.txt", "Theirs")
        store.reload()
        XCTAssertEqual(store.note("Loose note.txt")?.text, "Theirs")
    }

    func testConflictKeepsBothVersions() throws {
        try store.update("Loose note.txt", text: "Mine")
        try file("Loose note.txt", "Theirs")
        store.reload()
        try store.save()
        XCTAssertEqual(disk("Loose note.txt"), "Mine")
        XCTAssertEqual(disk("Loose note (other version).txt"), "Theirs")
        XCTAssertEqual(store.resolve("Loose note")?.text, "Mine")
    }

    func testAFileThatCannotBeReadIsNotOverwritten() throws {
        for isShared in [false, true] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let one = folder.appendingPathComponent("One.offshoot"), two = folder.appendingPathComponent("Two.offshoot")
            try "# One".write(to: one, atomically: true, encoding: .utf8)
            try "# Two".write(to: two, atomically: true, encoding: .utf8)
            let store = try NoteStore(folder: folder, isShared: isShared)
            try store.update("One.offshoot", text: "# One\n\nmine")
            try store.update("Two.offshoot", text: "# Two\n\nmine")
            let unreadable = Data([0xff, 0xfe, 0xff])
            try unreadable.write(to: one)
            XCTAssertThrowsError(try store.save())
            XCTAssertEqual(try Data(contentsOf: one), unreadable)
            XCTAssertEqual(try String(contentsOf: two, encoding: .utf8), "# Two\n\nmine", "other notes are still saved")
            XCTAssertEqual(store.note("One.offshoot")?.text, "# One\n\nmine", "the edit is kept to try again")
        }
    }

    func testASharedFolderSavesRenamesAndKeepsBothVersions() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try NoteStore(folder: folder, isShared: true)
        let note = try store.create(title: "One")
        try store.update(note.file, text: "# One\n\nphone")
        try "# One\n\nMac".write(to: store.url(note.file), atomically: true, encoding: .utf8)
        try store.save()
        XCTAssertEqual(try String(contentsOf: store.url("One.offshoot"), encoding: .utf8), "# One\n\nphone")
        XCTAssertEqual(try String(contentsOf: store.url("One (other version).offshoot"), encoding: .utf8), "# One\n\nMac")
        XCTAssertEqual(try store.rename("One.offshoot", to: "Two"), "Two.offshoot")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url("One.offshoot").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url("Two.offshoot").path))
    }

    func testTextReadInTheBackgroundNeverReplacesNewerWork() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["Edited", "Saved", "Renamed", "Untouched"] { try "# \(name)".write(to: folder.appendingPathComponent(name + ".offshoot"), atomically: true, encoding: .utf8) }
        let store = try NoteStore(folder: folder, isShared: true, readsNow: false)
        XCTAssertEqual(store.count, 0)
        for entry in store.accept(try NoteStore.list(folder)) {
            XCTAssertEqual(store.unreadFile(for: (entry.file as NSString).deletingPathExtension), entry.file)
            store.add(entry, text: try String(contentsOf: store.url(entry.file), encoding: .utf8))
        }
        XCTAssertTrue(store.unread.isEmpty)
        // Another device changes every file; they are listed, and work goes on here before their text arrives.
        for name in ["Edited", "Saved", "Renamed", "Untouched"] {
            try "# \(name)\n\nelsewhere".write(to: store.url(name + ".offshoot"), atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: store.url(name + ".offshoot").path)
        }
        let stale = store.accept(try NoteStore.list(folder))
        XCTAssertEqual(stale.count, 4)
        try store.update("Saved.offshoot", text: "# Saved\n\nhere"); try store.save()
        _ = try store.rename("Renamed.offshoot", to: "New name")
        try store.update("Edited.offshoot", text: "# Edited\n\nhere")
        for entry in stale { store.add(entry, text: "# old") }
        XCTAssertEqual(store.note("Edited.offshoot")?.text, "# Edited\n\nhere")
        XCTAssertEqual(store.note("Saved.offshoot")?.text, "# Saved\n\nhere")
        XCTAssertNil(store.note("Renamed.offshoot"))
        XCTAssertEqual(store.note("Untouched.offshoot")?.text, "# old")
    }
}
