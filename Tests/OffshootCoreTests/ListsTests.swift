import XCTest
@testable import OffshootCore

/// `|` marks the caret; two of them mark a selection.
final class ListsTests: XCTestCase {
    private func run(_ marked: String, _ work: (String, NSRange) -> Lists.Change?) -> String? {
        let parts = marked.components(separatedBy: "|")
        let start = (parts[0] as NSString).length
        guard let change = work(parts.joined(), NSRange(location: start, length: parts.count == 3 ? (parts[1] as NSString).length : 0)) else { return nil }
        let text = NSMutableString(string: parts.joined())
        for edit in change.edits { text.replaceCharacters(in: edit.range, with: edit.text) }
        if change.selection.length > 0 { text.insert("|", at: NSMaxRange(change.selection)) }
        text.insert("|", at: change.selection.location)
        return text as String
    }
    private func enter(_ text: String) -> String? { run(text) { Lists.newline(in: $0, selection: $1) } }
    private func tab(_ text: String) -> String? { run(text) { Lists.shift(in: $0, selection: $1, inward: true) } }
    private func back(_ text: String) -> String? { run(text) { Lists.shift(in: $0, selection: $1, inward: false) } }

    func testReturnInANestedBulletUnderANumberMakesAnotherNestedBullet() {
        XCTAssertEqual(enter("1. One\n    - nested|\n2. Two"), "1. One\n    - nested\n    - |\n2. Two")
    }
    func testReturnOnAnEmptyNestedBulletGoesToTheNumberedList() {
        XCTAssertEqual(enter("1. One\n    - nested\n    - |\n2. Two\n3. Three"), "1. One\n    - nested\n2. |\n3. Two\n4. Three")
    }
    func testReturnOnAnEmptyOuterItemEndsTheList() { XCTAssertEqual(enter("- a\n- |"), "- a\n|") }
    func testReturnInTheMiddleSplitsAnItem() { XCTAssertEqual(enter("- one| two\n- three"), "- one\n- |two\n- three") }
    func testReturnRenumbersWhatFollows() {
        XCTAssertEqual(enter("1. a|\n    1. x\n    2. y\n2. b\n3. c\n\nText\n\n1. z"), "1. a\n2. |\n    1. x\n    2. y\n3. b\n4. c\n\nText\n\n1. z")
    }
    func testNumbersPastTenGrow() { XCTAssertEqual(enter("8. a|\n9. b\n10. c"), "8. a\n9. |\n10. b\n11. c") }
    func testListsWithBlankLinesAreRenumberedButASeparateListIsNot() {
        XCTAssertEqual(enter("1. a|\n\n2. b\n\n1. c"), "1. a\n2. |\n\n3. b\n\n1. c")
    }
    func testListsNumberedAllOnesStaySo() { XCTAssertEqual(enter("1. a|\n1. b"), "1. a\n1. |\n1. b") }
    func testReturnContinuesACheckboxUnchecked() { XCTAssertEqual(enter("- [x] done|"), "- [x] done\n- [ ] |") }
    func testReturnElsewhereIsOrdinary() {
        XCTAssertNil(enter("Plain| text"))
        XCTAssertNil(enter("|- a"))
        XCTAssertNil(enter("2024. was|"[...].description.replacingOccurrences(of: ". ", with: " ")))
    }
    func testReturnReplacesASelection() { XCTAssertEqual(enter("- ab|cd|ef"), "- ab\n- |ef") }
    func testTabNestsAnItemAndClosesTheGapInTheNumbers() {
        XCTAssertEqual(tab("1. a\n2. b|\n3. c"), "1. a\n    1. b|\n2. c")
        XCTAssertEqual(tab("1. a\n    - x\n2. b|\n3. c"), "1. a\n    - x\n    - b|\n2. c")
        XCTAssertEqual(tab("1. a\n    1. x\n2. |b"), "1. a\n    1. x\n    2. |b")
    }
    func testTabOnTheFirstItemDoesNothing() { XCTAssertEqual(tab("- a|"), "- a|") }
    func testTabMovesNestedItemsAlong() { XCTAssertEqual(tab("- a\n- b|\n    - c\n- d"), "- a\n    - b|\n        - c\n- d") }
    func testShiftTabMovesAnItemOut() {
        XCTAssertEqual(back("1. a\n    - b|\n2. c"), "1. a\n2. b|\n3. c")
        XCTAssertEqual(back("- a\n    - b|\n        - c"), "- a\n- b|\n    - c")
        XCTAssertEqual(back("- a|"), "- a|")
    }
    func testTabMovesEverySelectedItem() { XCTAssertEqual(tab("- a\n- |b\n- c|"), "- a\n    - |b\n    - c|") }
    /// Deletes the selection, as the Delete key does.
    private func delete(_ text: String) -> String? { run(text) { Lists.deletion(in: $0, of: $1) } }

    func testDeletingALineClosesTheGapInTheNumbers() {
        XCTAssertEqual(delete("7. a\n8. b\n|9. c\n10. d\n|11. e\n12. f"), "7. a\n8. b\n|9. e\n10. f", "what happened in Anti-projects")
        XCTAssertEqual(delete("1. a|\n2. b|\n3. c"), "1. a|\n2. c", "taken out with the line break above it")
        XCTAssertEqual(delete("1. a\n2. b|\n|\n4. c\n5. d"), "1. a\n2. b|\n3. c\n4. d", "Delete in a line that was emptied first")
        XCTAssertEqual(delete("1. a\n2. |b\n3. |c\n4. d"), "1. a\n2. |c\n3. d", "from inside one line to inside the next")
        XCTAssertEqual(delete("1. a\n|2. b\n|3. c\n11. d"), "1. a\n|2. c\n3. d", "an older gap closes too")
    }
    func testDeletingTheFirstLineLetsTheNextTakeItsNumber() {
        XCTAssertEqual(delete("Text\n\n|1. a\n|2. b\n3. c"), "Text\n\n|1. b\n2. c")
        XCTAssertEqual(delete("|5. a\n6. b\n|7. c\n8. d"), "|5. c\n6. d", "a list that starts at 5 still does")
        XCTAssertEqual(delete("Text|\n1. a|\n2. b"), "Text|\n1. b")
    }
    func testDeletingRenumbersNestedItemsAndLeavesWhatIsUnderOthers() {
        XCTAssertEqual(delete("1. a\n    1. x\n|    2. y\n|    3. z\n2. b"), "1. a\n    1. x\n|    2. z\n2. b")
        XCTAssertEqual(delete("1. a\n|2. b\n    - x\n|3. c\n    1. y\n4. d"), "1. a\n|2. c\n    1. y\n3. d")
    }
    func testDeletingInAListWithBlankLines() {
        XCTAssertEqual(delete("1. a\n\n|2. b\n\n|3. c\n\n4. d"), "1. a\n\n|2. c\n\n3. d")
    }
    func testDeletingLeavesOtherTextAlone() {
        XCTAssertNil(delete("1. a\n2. |b|\n3. c"), "no line is gone")
        XCTAssertNil(delete("1. a\n1. b\n|1. c\n|1. d"), "a list numbered 1. 1. 1.")
        XCTAssertNil(delete("- a\n|- b\n|- c"))
        XCTAssertNil(delete("1. a\n2. b\n|3. c\n|"))
        XCTAssertNil(delete("One\n|Two\n|\n4. d"), "a list that starts at 4")
        XCTAssertNil(delete("1. a\n2. b\n\n|Text\n|\n7. c"), "another list")
        XCTAssertNil(delete("One\n|Two\n|Three"))
    }
    func testTabOutsideAListIsOrdinary() { XCTAssertNil(tab("Plain|")) }
}
