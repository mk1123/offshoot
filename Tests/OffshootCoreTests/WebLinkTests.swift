import XCTest
@testable import OffshootCore

final class WebLinkTests: XCTestCase {
    private let page = URL(string: "https://example.com/a_(b)#part")!

    /// The text after linking, with `|` around what is selected, or once where the caret is.
    private func linked(_ words: String, in text: String, to address: URL?) -> String? {
        guard let change = WebLink.adding(address, to: (text as NSString).range(of: words), in: text) else { return nil }
        var new = text as NSString
        for edit in change.edits { new = new.replacingCharacters(in: edit.range, with: edit.text) as NSString }
        let place = change.selection
        if place.length > 0 { new = new.replacingCharacters(in: NSRange(location: NSMaxRange(place), length: 0), with: "|") as NSString }
        return new.replacingCharacters(in: NSRange(location: place.location, length: 0), with: "|")
    }

    func testWordsAreLinkedToTheAddress() {
        XCTAssertEqual(linked("long walk", in: "A long walk home", to: page), "A [long walk](https://example.com/a_%28b%29#part)| home")
    }
    func testWithoutAnAddressTheCaretGoesWhereItBelongs() { XCTAssertEqual(linked("long walk", in: "A long walk home", to: nil), "A [long walk](|) home") }
    func testSpacesAroundTheWordsStayOutside() { XCTAssertEqual(linked(" long ", in: "A long walk", to: nil), "A [long](|) walk") }
    func testInALinkItsAddressIsSelected() { XCTAssertEqual(linked("long", in: "A [long walk](https://example.com/b) home", to: page), "A [long walk](|https://example.com/b|) home") }
    func testASelectedAddressGetsAName() { XCTAssertEqual(linked("https://example.com/b", in: "See https://example.com/b", to: page), "See [|](https://example.com/b)") }
    func testLinesAndBracketsCannotBeLinked() {
        XCTAssertNil(linked("one\ntwo", in: "one\ntwo", to: page))
        XCTAssertNil(linked("[[Other]]", in: "See [[Other]] now", to: page))
    }
}
