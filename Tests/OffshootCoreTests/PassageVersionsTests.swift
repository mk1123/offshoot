import XCTest
@testable import OffshootCore

/// The approved behaviour: what is selected gets versions, and a new version is written in the note itself.
final class PassageVersionsTests: XCTestCase {
    private final class Editor {
        var page: Page
        init(_ text: String) { page = Page(body: Content(text)) }
        var text: String { page.body.text }
        func find(_ words: String) -> NSRange { (text as NSString).range(of: words) }
        func open(_ selection: NSRange) -> PassageVersions? {
            PassageVersions(selection: selection, part: .body, content: { self.page.body }, run: { try? self.page.perform($0, by: .me) })
        }
        func type(_ new: String, replacing range: NSRange, in passage: PassageVersions) {
            let old = text
            page.body.replace(range, with: new, joining: passage.range)
            passage.follow(range, in: old, with: new)
        }
        /// Types at the end of the passage, one letter at a time.
        func append(_ new: String, to passage: PassageVersions) {
            for letter in new { type(String(letter), replacing: NSRange(location: NSMaxRange(passage.range), length: 0), in: passage) }
        }
        func words(_ passage: PassageVersions) -> [String] { passage.versions.map(\.content.text) }
    }

    func testTheSelectedWordIsChosenAndWideningComesBackToIt() throws {
        let editor = Editor("To nobody in particular. Then more.\n\nAnother paragraph.")
        let passage = try XCTUnwrap(editor.open(editor.find("particular")))
        XCTAssertEqual(passage.range, editor.find("particular"))
        XCTAssertEqual(passage.levels.map(\.title), ["Word", "Sentence", "Paragraph"])
        passage.choose(level: 1)
        XCTAssertEqual(editor.words(passage), ["To nobody in particular."])
        passage.choose(level: 2)
        XCTAssertEqual(editor.words(passage), ["To nobody in particular. Then more."])
        passage.choose(level: 0)
        XCTAssertEqual(editor.words(passage), ["particular"])
    }

    func testAnExactSelectionIsKeptAndACaretTakesItsWord() throws {
        let editor = Editor("To nobody in particular.")
        let selected = try XCTUnwrap(editor.open(editor.find("nobody in ")))
        XCTAssertEqual(editor.words(selected), ["nobody in"], "spaces around the selection are left out")
        XCTAssertEqual(selected.levels.map(\.title), ["Selection", "Sentence"], "a paragraph of one sentence is not listed twice")
        let caret = try XCTUnwrap(editor.open(NSRange(location: editor.find("body").location, length: 0)))
        XCTAssertEqual(editor.words(caret), ["nobody"])
        XCTAssertNil(Editor("One.\n\n").open(NSRange(location: 5, length: 0)), "a blank line has nothing to give versions")
    }

    func testANewVersionStartsAsTheCurrentWordingAndIsEditedInPlace() throws {
        let editor = Editor("The best way to nurture ideas is to wait. Then go.")
        let passage = try XCTUnwrap(editor.open(editor.find("The best way to nurture ideas is to wait.")))
        XCTAssertTrue(passage.write())
        XCTAssertEqual(editor.text, "The best way to nurture ideas is to wait. Then go.")
        editor.type("grow", replacing: editor.find("nurture"), in: passage)
        editor.append(" Really wait.", to: passage)
        editor.type("Maybe ", replacing: NSRange(location: 0, length: 0), in: passage)
        passage.finish()
        XCTAssertEqual(editor.text, "Maybe The best way to grow ideas is to wait. Really wait. Then go.")
        XCTAssertEqual(editor.words(passage), ["The best way to nurture ideas is to wait.", "Maybe The best way to grow ideas is to wait. Really wait."])
        passage.show(0)
        XCTAssertEqual(editor.text, "The best way to nurture ideas is to wait. Then go.")
    }

    func testDeletingAllOfANewVersionLosesNoOtherWording() throws {
        let editor = Editor("I like it.")
        let passage = try XCTUnwrap(editor.open(editor.find("like")))
        passage.write()
        editor.type("", replacing: passage.range, in: passage)
        editor.type("", replacing: NSRange(location: passage.range.location - 1, length: 1), in: passage) // one Delete too many
        XCTAssertEqual(editor.words(passage), ["like", ""])
        editor.append(" love", to: passage)
        passage.finish()
        XCTAssertEqual(editor.text, "I love it.")
        XCTAssertEqual(passage.versions.count, 2)
    }

    func testAnEmptyOrUnchangedNewVersionIsNotKept() throws {
        let editor = Editor("I like it.")
        let before = editor.page
        let unchanged = try XCTUnwrap(editor.open(editor.find("like")))
        unchanged.write(); unchanged.finish()
        XCTAssertEqual(editor.page, before)
        let empty = try XCTUnwrap(editor.open(editor.find("like")))
        empty.write(); editor.type("", replacing: empty.range, in: empty); empty.finish()
        XCTAssertEqual(editor.page, before)
    }

    func testCancellingGoesBackToTheWordingShownBefore() throws {
        let editor = Editor("I like it.")
        for word in ["love", "adore"] {
            let passage = try XCTUnwrap(editor.open(NSRange(location: 3, length: 0)))
            passage.write(); editor.type(word, replacing: passage.range, in: passage); passage.finish()
        }
        let passage = try XCTUnwrap(editor.open(NSRange(location: 3, length: 0)))
        passage.show(0)
        let before = editor.page
        passage.write(); editor.type("want", replacing: passage.range, in: passage)
        XCTAssertEqual(editor.text, "I want it.")
        passage.cancel()
        XCTAssertEqual(editor.page, before)
        XCTAssertEqual(editor.words(passage), ["like", "love", "adore"])
    }

    func testANewVersionOfASentenceKeepsTheVersionsInsideIt() throws {
        let editor = Editor("I like it. Go.")
        let word = try XCTUnwrap(editor.open(editor.find("like")))
        word.write(); editor.type("love", replacing: word.range, in: word); word.finish()
        let sentence = try XCTUnwrap(editor.open(editor.find("I love it.")))
        sentence.write(); editor.append(" Truly.", to: sentence); sentence.finish()
        XCTAssertEqual(editor.words(try XCTUnwrap(editor.open(NSRange(location: 3, length: 0)))), ["like", "love"])
        XCTAssertEqual(PageFile.read(PageFile.write(editor.page)), editor.page)
    }

    func testAPassageAtTheEndOfAnotherGrowsBoth() throws {
        let editor = Editor("I like it. Go now.")
        let outer = try XCTUnwrap(editor.open(editor.find("Go now.")))
        outer.write(); editor.type("Go soon", replacing: outer.range, in: outer); outer.finish()
        let inner = try XCTUnwrap(editor.open(editor.find("soon")))
        inner.write(); editor.append(" or later", to: inner); inner.finish()
        XCTAssertEqual(editor.words(inner), ["soon", "soon or later"])
        XCTAssertEqual(PageFile.read(PageFile.write(editor.page)), editor.page)
    }

    func testRemoving() throws {
        let editor = Editor("I like it.")
        let passage = try XCTUnwrap(editor.open(editor.find("like")))
        passage.write(); editor.type("love", replacing: passage.range, in: passage); passage.finish()
        passage.remove(1)
        XCTAssertEqual(editor.page, Page(body: Content("I like it.")))
        XCTAssertEqual(editor.words(passage), ["like"])
    }

    func testUndoingTheNewVersionEndsTheWriting() throws {
        let editor = Editor("I like it.")
        let before = editor.page
        let passage = try XCTUnwrap(editor.open(editor.find("like")))
        passage.write()
        let started = editor.page
        editor.type("love", replacing: passage.range, in: passage)
        var old = editor.text
        editor.page = started; passage.follow(changeFrom: old)
        XCTAssertNotNil(passage.writing)
        XCTAssertEqual(passage.range, editor.find("like"))
        old = editor.text
        editor.page = before; passage.follow(changeFrom: old)
        XCTAssertNil(passage.writing)
    }
}
