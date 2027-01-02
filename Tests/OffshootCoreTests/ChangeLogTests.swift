import XCTest
@testable import OffshootCore

final class ChangeLogTests: XCTestCase {
    private let games = """
    # Games

    ## Short

    [Cups](https://example.com/cups)
    Players: 2-4
    Quick and loud.

    [Foxes](https://example.com/foxes)

    ## Long

    [Canals](https://example.com/canals)
    Players: 2

    ## Games I no longer enjoy

    [Mist](https://example.com/mist) - Too slow.

    ---
    tags: #place/lists
    """

    func testAListNamesWhatWasAddedMovedAndRemoved() {
        let new = games.replacingOccurrences(of: "[Foxes](https://example.com/foxes)\n\n", with: "")
            .replacingOccurrences(of: "[Canals](https://example.com/canals)\nPlayers: 2\n", with: "[Harbour](https://example.com/harbour)\n")
            .replacingOccurrences(of: "Too slow.", with: "Too slow.\n\n[Canals](https://example.com/canals)\nPlayers: 2")
        XCTAssertEqual(ChangeLog.changes(from: games, to: new), .init(lines: ["Added: Harbour (to Long)", "Moved: Canals (to Games I no longer enjoy)", "Removed: Foxes (from Short)"]))
    }

    func testOnePlainListNeedsNoSection() {
        XCTAssertEqual(ChangeLog.changes(from: "# A\n\n1. One\n2. Two\n", to: "# A\n\n1. Zero\n2. One\n3. Three\n").lines, ["Added: Zero, Three", "Removed: Two"])
    }

    func testRewrittenWordsAreLeftForClaude() {
        let old = "# Rain\n\nI dislike rain.\n\nIt is loud.", new = "# Rain\n\nI have come to love walking in it.\n\nIt is loud."
        XCTAssertEqual(ChangeLog.changes(from: old, to: new), .init(before: ["I dislike rain."], after: ["I have come to love walking in it."]))
    }

    func testTagsOrderNumbersLinksAndTheChangeLogAreNoChanges() {
        let new = games.replacingOccurrences(of: "#place/lists", with: "#place/lists #topic/culture").replacingOccurrences(of: "example.com/mist", with: "example.com/other")
        let edit = ChangeLog.adding(["Added: Foxes"], on: "Jan 1, 2027", to: new)
        XCTAssertTrue(ChangeLog.changes(from: games, to: (new as NSString).replacingCharacters(in: edit.range, with: edit.text)).isEmpty)
    }

    private func added(_ lines: [String], _ day: String, _ text: String) -> String {
        let edit = ChangeLog.adding(lines, on: day, to: text)
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.text)
    }

    func testEntriesGoAboveTheTagsNewestFirstAndADayHasOne() {
        for tail in ["", "\n", "\n\n#topic/living #place/ideas\n", "\n\n---\nsource: https://example.com/a\ntags: #topic/living"] {
            var text = added(["Added: One"], "Jan 1, 2027", "# A\n\nWords." + tail)
            XCTAssertEqual(text, "# A\n\nWords.\n\n## Change log\n\n- *Jan 1, 2027*\n    - Added: One" + tail)
            text = added(["Added: Two"], "Jan 1, 2027", text)
            XCTAssertEqual(text, "# A\n\nWords.\n\n## Change log\n\n- *Jan 1, 2027*\n    - Added: One\n    - Added: Two" + tail)
            text = added(["Removed: Two"], "Feb 3, 2027", text)
            XCTAssertEqual(text, "# A\n\nWords.\n\n## Change log\n\n- *Feb 3, 2027*\n    - Removed: Two\n- *Jan 1, 2027*\n    - Added: One\n    - Added: Two" + tail)
        }
    }

    func testAnEmptyChangeLogBetweenOtherHeadingsIsUsed() {
        XCTAssertEqual(added(["Added: One"], "Jan 1, 2027", "# A\n\n## Change log\n\n## Requests\n1. Two\n"), "# A\n\n## Change log\n\n- *Jan 1, 2027*\n    - Added: One\n\n## Requests\n1. Two\n")
    }

    func testAColonInTheLastSentenceIsNoMetadata() {
        XCTAssertEqual(added(["Added: One"], "Jan 1, 2027", "# A\n\nRemember: be kind."), "# A\n\nRemember: be kind.\n\n## Change log\n\n- *Jan 1, 2027*\n    - Added: One")
    }
}

final class CopiesTests: XCTestCase {
    private var folder: URL!
    private let day = Date(timeIntervalSince1970: 1_798_830_000) // January 1, 2027
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-copies-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# Rain\n\n- One\n- Two\n".write(to: folder.appendingPathComponent("Rain.offshoot"), atomically: true, encoding: .utf8)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testEachEntryCoversWhatChangedSinceTheLastOne() throws {
        let store = try NoteStore(folder: folder)
        try store.keepFirstCopies(now: day)
        try store.update("Rain.offshoot", text: "# Rain\n\n- One\n- Two\n- Three\n")
        XCTAssertEqual(store.changes(in: "Rain.offshoot")?.lines, ["Added: Three"])
        _ = try store.log(["Added: Three"], in: "Rain.offshoot", comparedWith: store.note("Rain.offshoot")!.text, now: day + 60)
        XCTAssertEqual(store.changes(in: "Rain.offshoot"), .init())
        XCTAssertTrue(store.note("Rain.offshoot")!.text.hasSuffix("- Three\n\n## Change log\n\n- *\(Date.FormatStyle.dateTime.month(.abbreviated).day().year().locale(Locale(identifier: "en_US")).format(day + 60))*\n    - Added: Three\n"))
        let file = try XCTUnwrap(store.rename("Rain.offshoot", to: "Storms"))
        try store.update(file, text: store.note(file)!.text.replacingOccurrences(of: "- Two\n", with: ""))
        XCTAssertEqual(store.changes(in: file)?.lines, ["Renamed from “Rain”", "Removed: Two"])
    }

    /// Dropbox takes the space off the end of a folder's name.
    func testANoteWhoseNameEndsInASpaceFindsItsCopy() throws {
        try "# Snow\n\n- One\n".write(to: folder.appendingPathComponent("Snow. .offshoot"), atomically: true, encoding: .utf8)
        let store = try NoteStore(folder: folder), copies = folder.appendingPathComponent(".changelog")
        try store.keepFirstCopies(now: day)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: copies.path)), ["Rain", "Snow."])
        try store.keepFirstCopies(now: Date() + 8 * 86_400)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: copies.appendingPathComponent("Snow.").path).count, 1, "it is kept once")
        XCTAssertEqual(store.changes(in: "Snow. .offshoot"), .init())
    }

    func testOneUndoTakesAnEntryBackAndItCanBeMadeAgain() throws {
        let store = try NoteStore(folder: folder), new = "# Rain\n\n- One\n- Two\n- Three\n"
        try store.keepFirstCopies(now: day)
        try store.update("Rain.offshoot", text: new)
        _ = try store.log(["Added: Three"], in: "Rain.offshoot", comparedWith: new, now: day + 60)
        _ = try store.undo("Rain.offshoot")
        XCTAssertEqual(store.note("Rain.offshoot")?.text, new)
        XCTAssertEqual(store.changes(in: "Rain.offshoot")?.lines, ["Added: Three"])
    }

    func testWordsTypedWhileClaudeWritesBelongToTheNextEntry() throws {
        let store = try NoteStore(folder: folder), compared = "# Rain\n\n- One\n- Two\n- Three\n"
        try store.keepFirstCopies(now: day)
        try store.update("Rain.offshoot", text: compared + "- Four\n")
        _ = try store.log(["Added: Three"], in: "Rain.offshoot", comparedWith: compared, now: day + 60)
        XCTAssertEqual(store.changes(in: "Rain.offshoot")?.lines, ["Added: Four"])
    }

    func testANewNoteGetsItsFirstCopyAfterAWeekAlone() throws {
        let store = try NoteStore(folder: folder)
        try store.keepFirstCopies()
        let note = try store.create(title: "Snow")
        try store.update(note.file, text: "# Snow\n\n- One\n")
        try store.save()
        try store.keepFirstCopies()
        XCTAssertNil(store.changes(in: note.file))
        try store.keepFirstCopies(now: Date() + 8 * 86_400)
        XCTAssertEqual(store.changes(in: note.file), .init())
    }

    func testAQuoteMustBeInTheOlderText() {
        let changes = ChangeLog.Changes(before: ["I use notes as a \"second brain\" and don’t mind."], after: ["I stopped."])
        XCTAssertEqual(ChangeLog.lines(in: "Before: \"I use notes as a 'second brain'\". Now: I stopped.\n- New: I rest.\nRemoved: \"I love notes\"", for: changes), ["Before: \"I use notes as a 'second brain'\". Now: I stopped.", "New: I rest."])
        XCTAssertEqual(ChangeLog.lines(in: "NONE", for: changes), [])
        XCTAssertNil(ChangeLog.lines(in: "I could not do this.", for: changes))
    }
}

final class PublishedChangeLogTests: XCTestCase {
    func testEntriesAreNoItemsOfAPublishedList() {
        XCTAssertEqual(PublishedText.items("- One\n- Two\n\n## Change log\n\n- *Jan 1, 2027*\n    - Added: Two"), ["One", "Two"])
    }
}
