import XCTest
@testable import OffshootCore

/// Bold and italic from a button or a shortcut, on the Mac and the iPhone.
final class EmphasisTests: XCTestCase {
    /// Applies a change the way the apps do, and returns the text and what is selected.
    private func toggle(_ mark: String, older: String? = nil, _ words: String, in content: inout Content) -> String {
        let range = (content.text as NSString).range(of: words)
        let change = Emphasis.toggled(mark, older: older, in: content.text, at: range)
        for edit in change.edits { content.replace(edit.range, with: edit.text) }
        return (content.text as NSString).substring(with: change.selection)
    }

    func testMarksGoAroundTheWordsAndAwayAgain() {
        var note = Content("One two")
        XCTAssertEqual(toggle("*", older: "**", "One", in: &note), "One")
        XCTAssertEqual(note.text, "*One* two")
        XCTAssertEqual(toggle("*", older: "**", "One", in: &note), "One")
        XCTAssertEqual(note.text, "One two")
        XCTAssertEqual(toggle("_", "two", in: &note), "two")
        XCTAssertEqual(note.text, "One _two_")
    }

    func testTheOlderMarksAndMarksThatAreSelectedGoAway() {
        var older = Content("an **older** word")
        XCTAssertEqual(toggle("*", older: "**", "older", in: &older), "older")
        XCTAssertEqual(older.text, "an older word")
        var selected = Content("an *odd* word")
        XCTAssertEqual(toggle("*", older: "**", "*odd*", in: &selected), "odd")
        XCTAssertEqual(selected.text, "an odd word")
    }

    func testWithNoWordTheMarksWaitForOne() {
        let change = Emphasis.toggled("*", in: "a ", at: NSRange(location: 2, length: 0))
        XCTAssertEqual(change, Lists.Change(edits: [.init(range: NSRange(location: 2, length: 0), text: "**")], selection: NSRange(location: 3, length: 0)))
    }

    func testFadedWordsStayFaded() throws {
        var page = Page(body: Content("Stay with me now"))
        _ = try page.perform(.ghost(part: .body, range: NSRange(location: 5, length: 4)), by: .me)
        XCTAssertEqual(toggle("*", "with me", in: &page.body), "with me")
        XCTAssertEqual(page.body.text, "Stay *with me* now")
        XCTAssertEqual(page.body.spans.map { (page.body.text as NSString).substring(with: $0.range) }, ["with"])
    }
}
