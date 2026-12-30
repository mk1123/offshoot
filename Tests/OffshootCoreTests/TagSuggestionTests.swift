import XCTest
@testable import OffshootCore

final class TagSuggestionTests: XCTestCase {
    private func typed(_ text: String) -> String? { Tag.unfinished(caret: (text as NSString).length, in: text)?.query }

    func testATagIsBeingTyped() {
        XCTAssertEqual(typed("See #"), "")
        XCTAssertEqual(typed("See #cul"), "cul")
        XCTAssertEqual(typed("tags: #place/ideas #topic/c"), "topic/c")
        XCTAssertEqual(typed("# Title\n\n#w"), "w")
    }

    func testAHeadingLinkOrNumberIsNoTag() {
        XCTAssertNil(typed("#"), "the start of a heading")
        XCTAssertNil(typed("# "))
        XCTAssertNil(typed("##"))
        XCTAssertNil(typed("See #cul "))
        XCTAssertNil(typed("https://a.com/b#cul"))
        XCTAssertNil(typed("[here](#cul"))
        XCTAssertNil(typed("`#cul"))
        XCTAssertNil(typed("We are #1"))
    }

    func testOnlyTheTagUpToTheCaretCounts() {
        XCTAssertNil(Tag.unfinished(caret: 2, in: "#culture"), "the caret is inside a tag that is there already")
        XCTAssertEqual(Tag.unfinished(caret: 6, in: "a #cul and more")?.range, NSRange(location: 2, length: 4))
    }

    private func store(_ notes: [String: String]) throws -> NoteStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        for (name, text) in notes { try text.write(to: folder.appendingPathComponent(name + ".offshoot"), atomically: true, encoding: .utf8) }
        return try NoteStore(folder: folder)
    }

    func testTopicsComeFirstThenTheTagsUsedMost() throws {
        let store = try store(["A": "# A\n\n#quotes #work", "B": "# B\n\n#quote", "C": "# C\n\n#quotes", "D": "# D\n\n#wor"])
        XCTAssertEqual(store.tagSuggestions(for: "wor", excluding: "D.offshoot").map(\.tag), ["#topic/work", "#topic/world", "#work"], "by the last part of a name too, and not the word being typed")
        XCTAssertEqual(store.tagSuggestions(for: "quo", excluding: "D.offshoot").map(\.tag), ["#quotes", "#quote"])
        XCTAssertEqual(store.tagSuggestions(for: "topic/cu", excluding: "D.offshoot").map(\.tag), ["#topic/culture"])
        XCTAssertEqual(store.tagSuggestions(for: "", excluding: "D.offshoot").map(\.tag), Topic.started.map { "#topic/" + $0.name })
    }

    func testAFinishedTagAndPlacesAreNotSuggested() throws {
        let store = try store(["A": "# A\n\n#quote #quotes #work #place/ideas"])
        XCTAssertEqual(store.tagSuggestions(for: "quote", excluding: "").map(\.tag), [], "Return after a whole tag starts a new line")
        XCTAssertEqual(store.tagSuggestions(for: "work", excluding: "").map(\.tag), ["#topic/work"], "a topic is still offered")
        XCTAssertEqual(store.tagSuggestions(for: "topic/ai", excluding: "").map(\.tag), [])
        XCTAssertEqual(store.tagSuggestions(for: "ide", excluding: "").map(\.tag), [], "a note is moved with its own command")
        XCTAssertEqual(store.tagSuggestions(for: "zzz", excluding: "").map(\.tag), [])
    }

    func testATopicTypedInANoteThatHasOneReplacesIt() {
        let text = "# A\n\nWords #cul here\n\n#topic/world"
        XCTAssertEqual(Topic.completed("culture", at: NSRange(location: 11, length: 4), in: text)?.text, "# A\n\nWords here\n\n#topic/culture")
        XCTAssertNil(Topic.completed("culture", at: NSRange(location: 11, length: 4), in: "# A\n\nWords #cul here"), "without one it stays where it is typed")
        XCTAssertNil(Topic.completed("culture", at: NSRange(location: 5, length: 10), in: "# A\n\n#topic/cul"), "nor is what is typed taken for one")
    }

    func testTheCaretStaysWhereTheTagWasTyped() throws {
        let above = try XCTUnwrap(Topic.completed("culture", at: NSRange(location: 21, length: 4), in: "tags: #topic/ai\n\nOne #cul two"))
        XCTAssertEqual(above.text, "tags: #topic/culture\n\nOne two")
        XCTAssertEqual((above.text as NSString).substring(from: above.caret), " two")
        let below = try XCTUnwrap(Topic.completed("culture", at: NSRange(location: 4, length: 4), in: "One #cul two\n\n#topic/ai"))
        XCTAssertEqual((below.text as NSString).substring(to: below.caret), "One")
    }

    func testFilingANoteUnderATopicKeepsItsDate() throws {
        let store = try store(["A": "# A"]), old = try XCTUnwrap(store.note("A.offshoot")).modified
        _ = try store.setTopic("ai", on: "A.offshoot")
        XCTAssertEqual(store.note("A.offshoot")?.modified, old)
        XCTAssertEqual(store.note("A.offshoot")?.topic, "ai")
    }
}
