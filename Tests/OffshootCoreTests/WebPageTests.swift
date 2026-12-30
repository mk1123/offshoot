import XCTest
@testable import OffshootCore

final class WebPageTests: XCTestCase {
    private let page = URL(string: "https://en.wikipedia.org/wiki/Third_place")!

    func testWhatCountsAsAnAddress() {
        XCTAssertEqual(WebPage.address(in: " https://example.com/a?b=c ")?.absoluteString, "https://example.com/a?b=c")
        XCTAssertEqual(WebPage.address(in: "paulgraham.com/greatwork.html")?.absoluteString, "https://paulgraham.com/greatwork.html")
        XCTAssertEqual(WebPage.address(in: "www.example.org")?.absoluteString, "https://www.example.org")
        for title in ["Third places", "notes.md", "v2.final", "see https://example.com", "https://", "e.g. this", "file:///etc/hosts", "javascript:alert(1)"] {
            XCTAssertNil(WebPage.address(in: title), title)
        }
    }

    func testTheSamePageHasOneNote() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try NoteStore(folder: folder)
        let mentions = try store.create(title: "Mentions it")
        try store.update(mentions.file, text: "# Mentions it\n\nI read https://en.wikipedia.org/wiki/Third_place today.")
        XCTAssertNil(store.note(about: page), "a note that only mentions the address is not the page's note")
        let note = try store.create(title: "Third place")
        try store.update(note.file, text: "# Third place\n\nhttps://en.wikipedia.org/wiki/Third_place\n\nMine.")
        for same in ["https://en.wikipedia.org/wiki/Third_place#History", "http://en.wikipedia.org/wiki/Third_place/", "https://en.wikipedia.org/wiki/Third_place?utm_source=x"] {
            XCTAssertEqual(store.note(about: URL(string: same)!)?.file, note.file, same)
        }
        XCTAssertNil(store.note(about: URL(string: "https://en.wikipedia.org/wiki/Third_place?page=2")!))
    }

    func testAnAddressGoesUnderTheTitleOnce() {
        XCTAssertEqual(WebPage.adding(page, to: "# Third places\n\n"), "# Third places\n\nhttps://en.wikipedia.org/wiki/Third_place\n\n")
        XCTAssertEqual(WebPage.adding(page, to: "# Third places\n\nMine.\n\n#place/ideas"), "# Third places\n\nhttps://en.wikipedia.org/wiki/Third_place\n\nMine.\n\n#place/ideas")
        let same = "# Third places\n\nhttps://en.wikipedia.org/wiki/Third_place\n\nMine."
        XCTAssertEqual(WebPage.adding(page, to: same), same)
        XCTAssertNil(WebPage.adding(URL(string: "https://example.com")!, to: same), "the note is about another page")
    }

    func testOnlyAWholeAddressInALinkMeansAPage() {
        XCTAssertNotNil(WebPage.address(inLink: "https://x.com/jack/status/20"))
        XCTAssertNil(WebPage.address(inLink: "fast.ai"), "this can be a title")
        XCTAssertNil(WebPage.address(inLink: "Andy Matuschak's post"))
    }

    func testAPostOnXIsNamedByItsAuthorAndWords() {
        let post = URL(string: "https://x.com/jack/status/20")!
        func name(_ title: String) -> String? { WebPage.name(title, at: post) }
        XCTAssertEqual(name("jack on X: \"just setting up my twttr\" / X"), "jack: just setting up my twttr")
        XCTAssertEqual(name("(3) jack on X: \"just setting\nup https://t.co/abc\" / X"), "jack: just setting up")
        XCTAssertEqual(name("jack on X: \"https://t.co/abc\" / X"), "Post by jack")
        XCTAssertEqual(name("jack on X: \"one two three four five six seven eight nine ten eleven twelve\" / X"), "jack: one two three four five six seven eight nine ten…")
        XCTAssertNil(name("X")); XCTAssertNil(name("")); XCTAssertNil(name("Post Not Found - X | 404 Error"))
        XCTAssertEqual(WebPage.name("X", at: page), "X", "other sites keep their titles")
    }

    func testAQuoteLinksBackToItsPassage() {
        XCTAssertEqual(WebPage.quote("a calm, well-lit place", title: "Third place", url: page),
                       "> a calm, well-lit place\n> [Third place](https://en.wikipedia.org/wiki/Third_place#:~:text=a%20calm%2C%20well%2Dlit%20place)")
    }

    func testALongPassageLinksByItsFirstAndLastWords() {
        let words = (1...30).map { "word\($0)" }.joined(separator: " ")
        XCTAssertTrue(WebPage.quote(words, title: "T", url: page).hasSuffix("#:~:text=word1%20word2%20word3%20word4%20word5,word26%20word27%20word28%20word29%20word30)"))
    }

    func testQuotesAreFoundAgainForTheirOwnPageOnly() {
        let odd = URL(string: "https://en.wikipedia.org/wiki/Bar_(establishment)")!
        let note = "# Third place\n\n" + WebPage.quote("First  part.\n\nSecond part.", title: "Third [place]", url: page) + "\n\nMine.\n\n> My own quote.\n\n"
            + WebPage.quote("About bars.", title: "Bar", url: odd) + "\n"
        XCTAssertEqual(WebPage.quotes(in: note, from: page), ["First part.", "Second part."])
        XCTAssertEqual(WebPage.quotes(in: note, from: odd), ["About bars."])
    }
}
