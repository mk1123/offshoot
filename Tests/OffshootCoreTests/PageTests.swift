import XCTest
@testable import OffshootCore

final class PageTests: XCTestCase {
    private func page(_ file: String) -> Page { PageFile.read(file) }
    private func range(_ words: String, in page: Page, _ part: Part = .body) -> NSRange { (page[part].text as NSString).range(of: words) }
    private let ideas = "How do you {=*nurture|grow|develop=} ideas?"

    // MARK: File

    func testReadsVersionsGhostsAndOverflow() {
        let page = page("How do you {=*nurture|grow|ai:develop=} ideas?\n{~Not sure.~}\n\n=== overflow ===\nLater.")
        XCTAssertEqual(page.body.text, "How do you nurture ideas?\nNot sure.")
        XCTAssertEqual(page.overflow.text, "Later.")
        XCTAssertEqual(page.body.versions(of: 0).map(\.content.text), ["nurture", "grow", "develop"])
        XCTAssertEqual(page.body.versions(of: 0).map(\.author), [.me, .me, .ai])
        XCTAssertTrue(page.body.spans[1].isGhost)
    }

    func testOrdinaryMarkdownIsUnchanged() {
        let text = "---\ntags: #a\n---\n\n# Sets \\{1\\}\n\n| a | b |\n|---|---|\n\n`x = {}` and {y} = a|b \\\\ end\\"
        XCTAssertEqual(PageFile.write(Page(body: Content(text))), text)
        XCTAssertEqual(page(text).body, Content(text))
    }

    func testMarksThatDoNotFitTogetherAreText() {
        for text in ["{=one|two=}", "{=*one", "{~open", "a =} b ~} c", "{=*a|*b=}", "{=*alone=}"] {
            XCTAssertEqual(page(text).body.text, text)
            XCTAssertEqual(page(PageFile.write(page(text))), page(text), text)
        }
    }

    /// Any page survives being written and read, whatever characters are in it.
    func testEveryPageSurvivesTheFile() {
        var random = SystemRandomNumberGenerator()
        let bits = ["{", "=", "~", "+", "}", "|", "*", "ai:", "\\", "a", " ", "\n", "=== overflow ===", "\n=== points ===\n", "=== points showing ===", "{@", "@}", "1:", "é", "👍"]
        func text() -> String { (0..<Int.random(in: 0...6, using: &random)).map { _ in bits.randomElement(using: &random)! }.joined() }
        func content(_ depth: Int) -> Content {
            var result = Content()
            for _ in 0..<Int.random(in: 1...3, using: &random) {
                result.text += text()
                guard depth > 0, Bool.random() else { continue }
                let inner = content(depth - 1), place = result.length
                func versions() -> [Version] { (0..<Int.random(in: 0...2, using: &random)).map { _ in Version(content: content(depth - 1), author: Bool.random() ? .me : .ai) } }
                var kind = Span.Kind.variants(Variants(before: versions(), author: Bool.random() ? .me : .ai, after: versions() + [Version(content: Content(text()), author: .me)]))
                if inner.length > 0, Bool.random() { kind = Bool.random() ? .aiText : .ghost(Bool.random() ? .me : .ai) }
                result.text += inner.text
                result.spans += [Span(range: NSRange(location: place, length: inner.length), kind: kind)] + inner.spans.map { $0.shifted(place) }
            }
            return result
        }
        for _ in 0..<2_000 {
            let page = Page(body: content(2), overflow: content(1), rounds: (0..<Int.random(in: 0...3, using: &random)).map { _ in content(1) })
            let file = PageFile.write(page)
            let read = PageFile.read(file)
            XCTAssertEqual(read.body.text, page.body.text, file)
            XCTAssertEqual(read.overflow.text, page.overflow.text, file)
            XCTAssertEqual(read.rounds.map(\.text), page.rounds.map(\.text), file)
            XCTAssertEqual(PageFile.write(read), file)
            // An emptied passage at the edge of another one is read as part of it.
            if !(page.body.spans + page.overflow.spans).contains(where: { $0.range.length == 0 }), !file.contains("*|"), !file.contains("*=}") {
                XCTAssertEqual(read.body, page.body, file)
            }
            if PageFile.write(read) != file { return }
        }
    }

    func testAnEmptiedPassageBelongsToOnlyOneNeighbour() {
        let file = "{=*one|two=}{~{=*|gone=}faded~}"
        XCTAssertEqual(PageFile.write(page(file)), file)
    }

    func testBadlyNestedMarksAreReadQuickly() {
        let text = String(repeating: "{=*a|{~", count: 300)
        XCTAssertEqual(page(text).body.text, text)
    }

    // MARK: Versions

    func testAddingAndSwitchingVersions() throws {
        var page = Page(body: Content("I like small seeds."))
        try page.perform(.addVersion(part: .body, range: range("small", in: page), text: "tiny"), by: .me)
        XCTAssertEqual(page.body.text, "I like small seeds.")
        try page.perform(.showVersion(part: .body, passage: 0, version: 1), by: .me)
        XCTAssertEqual(PageFile.write(page), "I like {=small|*tiny=} seeds.")
        try page.perform(.showVersion(part: .body, passage: 0, version: 0), by: .me)
        XCTAssertEqual(PageFile.write(page), "I like {=*small|tiny=} seeds.")
    }

    func testAWordKeepsItsVersionsInsideASentenceWithVersions() throws {
        var page = page("{=*I {=*like|love=} it.|Yes.=} Next {~faded~}")
        try page.perform(.showVersion(part: .body, passage: 0, version: 1), by: .me)
        XCTAssertEqual(page.body.text, "Yes. Next faded")
        XCTAssertEqual(PageFile.write(page), "{=I {=*like|love=} it.|*Yes.=} Next {~faded~}")
        try page.perform(.showVersion(part: .body, passage: 0, version: 0), by: .me)
        XCTAssertEqual(PageFile.write(page), "{=*I {=*like|love=} it.|Yes.=} Next {~faded~}")
    }

    func testRemovingTheSecondToLastVersionEndsThePassage() throws {
        var page = page(ideas)
        try page.perform(.removeVersion(part: .body, passage: 0, version: 0), by: .me)
        XCTAssertEqual(PageFile.write(page), "How do you {=*grow|develop=} ideas?")
        try page.perform(.removeVersion(part: .body, passage: 0, version: 1), by: .me)
        XCTAssertEqual(PageFile.write(page), "How do you grow ideas?")
    }

    func testSettlingKeepsTheVersionShowing() throws {
        var page = page("{=a|*b=}")
        try page.perform(.settle(part: .body, passage: 0), by: .me)
        XCTAssertEqual(PageFile.write(page), "b")
    }

    func testRewritingAnAIVersionMakesItMine() throws {
        var page = page("{=*a|ai:b=}")
        try page.perform(.editVersion(part: .body, passage: 0, version: 1, text: "bc"), by: .me)
        XCTAssertEqual(PageFile.write(page), "{=*a|bc=}")
    }

    // MARK: Typing

    private func typed(_ words: String, over old: String, in file: String) -> String {
        var page = page(file)
        page.body.replace(range(old, in: page), with: words)
        return PageFile.write(page)
    }

    func testTypingAroundAPassage() {
        XCTAssertEqual(typed("tend", over: "nurture", in: ideas), "How do you {=*tend|grow|develop=} ideas?")
        XCTAssertEqual(typed("we", over: "you", in: ideas), "How do we {=*nurture|grow|develop=} ideas?")
        XCTAssertEqual(typed("", over: "you nurture ", in: ideas), "How do ideas?")
        XCTAssertEqual(typed("", over: "nurture", in: ideas), "How do you {=*|grow|develop=} ideas?")
        XCTAssertEqual(typed("", over: "ture ide", in: ideas), "How do you {=*nur|grow|develop=}as?")
    }

    func testTextTypedAfterAPassageJoinsItOnlyWithinTheWord() {
        for (words, expected) in [("d", "{=*grow" + "d|b=} it"), (" up", "{=*grow|b=} up it"), (",", "{=*grow|b=}, it")] {
            var page = page("{=*grow|b=} it")
            page.body.replace(NSRange(location: 4, length: 0), with: words)
            XCTAssertEqual(PageFile.write(page), expected)
        }
    }

    // MARK: Ghosts and overflow

    func testGhostingTwiceIsOneGhost() throws {
        var page = page("One. {~Two.~} Three.")
        try page.perform(.ghost(part: .body, range: range("One. Two.", in: page)), by: .me)
        XCTAssertEqual(PageFile.write(page), "{~One. Two.~} Three.")
    }

    func testAGhostNeverCutsThroughVersions() throws {
        var page = page(ideas)
        try page.perform(.ghost(part: .body, range: range("ture ideas", in: page)), by: .me)
        XCTAssertEqual(PageFile.write(page), "How do you {~{=*nurture|grow|develop=} ideas~}?")
    }

    func testExportLeavesOutGhosts() {
        XCTAssertEqual(page("One. {~Two.~} {=*Three|3=}.").body.withoutGhosts, "One. Three.")
        XCTAssertEqual(page("One. {~Two.~}").body.withoutGhosts, "One.")
    }

    func testSettingAsideClosesTheGap() throws {
        var page = page("One. {=*Two|2=}. Three.\n\nFour.\n\nFive.")
        try page.perform(.setAside(range: range("Two.", in: page)), by: .me)
        try page.perform(.setAside(range: range("Four.", in: page)), by: .me)
        XCTAssertEqual(PageFile.write(page), "One. Three.\n\nFive.\n\n=== overflow ===\n{=*Two|2=}.\n\nFour.")
    }

    func testBringingBack() throws {
        var page = page("One. \n\n=== overflow ===\n{=*Two|2=}.\n\nFour.")
        try page.perform(.bringBack(range: range("Two.", in: page, .overflow), to: 5), by: .me)
        XCTAssertEqual(PageFile.write(page), "One. {=*Two|2=}.\n\n=== overflow ===\nFour.")
    }

    // MARK: AI

    func testAnAICanOnlyAdd() throws {
        var page = page("One. {=*Two|2=}. Three.")
        try page.perform(.addVersion(part: .body, range: range("Two", in: page), text: "II"), by: .ai)
        try page.perform(.ghost(part: .body, range: range("Three.", in: page)), by: .ai)
        try page.perform(.addToOverflow(text: "Maybe."), by: .ai)
        XCTAssertEqual(PageFile.write(page), "One. {=*Two|2|ai:II=}. {~ai:Three.~}\n\n=== overflow ===\n{+Maybe.+}")
        let before = page
        for command: Command in [.showVersion(part: .body, passage: 0, version: 1), .settle(part: .body, passage: 0), .unghost(part: .body, passage: 1),
                                 .editVersion(part: .body, passage: 0, version: 0, text: "x"), .removeVersion(part: .body, passage: 0, version: 0),
                                 .setAside(range: NSRange(location: 0, length: 4)), .bringBack(range: NSRange(location: 0, length: 5), to: 0)] {
            XCTAssertThrowsError(try page.perform(command, by: .ai)) { XCTAssertEqual($0 as? Refusal, .notAllowedForAI) }
        }
        XCTAssertEqual(page, before)
    }

    func testCommandsCanBeSentAsJSON() throws {
        let command = Command.addVersion(part: .body, range: NSRange(location: 0, length: 3), text: "Two")
        XCTAssertEqual(try JSONDecoder().decode(Command.self, from: JSONEncoder().encode(command)), command)
    }

    // MARK: Passages

    func testWordSentenceParagraph() {
        let text = "Intro.\n\n- First one here. Second isn't long.\n\nEnd"
        let caret = NSRange(location: (text as NSString).range(of: "isn't").location + 2, length: 0)
        let found = Passage.allCases.map { $0.range(around: caret, in: text).map { (text as NSString).substring(with: $0) } }
        XCTAssertEqual(found, ["isn't", "Second isn't long.", "First one here. Second isn't long."])
        XCTAssertEqual(Passage.paragraph.range(around: NSRange(location: 3, length: 0), in: "# A title"), NSRange(location: 2, length: 7))
        XCTAssertNil(Passage.word.range(around: NSRange(location: 7, length: 0), in: text))
    }
}
