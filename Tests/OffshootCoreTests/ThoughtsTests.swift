import XCTest
@testable import OffshootCore

final class ThoughtsTests: XCTestCase {
    private var folder: URL!
    private var store: NoteStore!
    private let metr = URL(string: "https://metr.org/report/")!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try NoteStore(folder: folder)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func note(_ title: String, _ text: String, in place: Place = .journal) throws -> String {
        let file = try store.create(title: title, in: place).file
        return try store.update(file, text: "# \(title)\n\n" + text)
    }
    private func text(_ file: String) -> String { store.note(file)!.text }
    private func reread(_ file: String) throws -> Page { try store.save(); return PageFile.read(try String(contentsOf: store.url(file), encoding: .utf8)) }
    private func place(_ words: String, in file: String) -> Int { (text(file) as NSString).range(of: words).location }

    func testAPassageIsKeptWithTheThoughtAndNotInItsText() throws {
        let file = try note("METR", "https://metr.org/report/\n\n#place/reading")
        let quote = Quote("Rates went down.\n\n=== points ===\n#not a name", title: "The [real] report", url: metr)
        let done = try store.write("They cheat less.", behind: [.quote(quote)], in: file)
        XCTAssertEqual(text(done.file), "# METR\n\nhttps://metr.org/report/\n\nThey cheat less.\n\n#place/reading")
        var kept = quote
        kept.title = "The real report"
        XCTAssertEqual(try reread(done.file).body.thought(at: done.range.location)?.behind, [.quote(kept)])
        XCTAssertEqual(try reread(done.file).body.text, text(done.file))
    }

    func testOrdinaryNotesWithSuchSignsStayAsTheyAre() {
        for text in ["{#abc:x#} and #} and {#", "=== passages ===\n#abc\n> x", "\\{#abc:x#}"] {
            let page = Page(body: Content(text), overflow: Content(text))
            XCTAssertEqual(PageFile.read(PageFile.write(page)), page, text)
        }
    }

    func testEditingKeepsAThoughtOnItsLine() throws {
        let file = try note("A", "One.\n\nTwo.\n\nThree.")
        var now = try store.add([.quote(Quote("a"))], toLineAt: place("One", in: file), in: file)
        now = try store.add([.quote(Quote("b"))], toLineAt: place("Two", in: now), in: now)
        now = try store.type(now, replacing: NSRange(location: place("One.", in: now) + 4, length: 0), with: " And more.")
        XCTAssertEqual(store.thoughts(in: now)[0].thought?.behind, [.quote(Quote("a"))])
        XCTAssertEqual(store.thoughts(in: now)[0].text, "One. And more.")
        now = try store.type(now, replacing: NSRange(location: place(" And", in: now), length: 1), with: "\n\n")
        XCTAssertEqual(store.thoughts(in: now).map { $0.thought?.behind.count ?? 0 }, [1, 0, 1, 0])
        let gap = place("And more.", in: now) + 9
        now = try store.type(now, replacing: NSRange(location: gap, length: 2), with: " ")
        XCTAssertEqual(store.thoughts(in: now).map(\.text), ["One.", "And more. Two.", "Three."])
        XCTAssertEqual(store.thoughts(in: now)[1].thought?.behind, [.quote(Quote("b"))])
    }

    func testAThoughtFromAnotherNoteFollowsItsWordsAndItsNotesName() throws {
        let source = try note("METR", "They decide this."), essay = try note("Essay", "See [[METR]].")
        let date = store.note(source)!.modified
        let support = try XCTUnwrap(store.support(at: place("They", in: source), in: source))
        XCTAssertEqual(store.note(source)!.modified, date)
        let done = try store.write("Nobody else decides.", behind: [support], in: essay)
        let now = try store.type(store.resolve("METR")!.file, replacing: NSRange(location: place("They", in: store.resolve("METR")!.file), length: 4), with: "Anthropic")
        _ = try store.rename(now, to: "METR report")
        let written = place("Nobody", in: done.file) // the link above it got longer
        let behind = try XCTUnwrap(store.note(done.file)?.page.body.thought(at: written)?.behind.first)
        XCTAssertEqual(store.line(of: behind)?.text, "Anthropic decide this.")
        XCTAssertEqual(try reread(done.file).body.thought(at: written)?.behind.first, behind)
    }

    func testUndoInTheSourceKeepsWhatAnEssayPointsAt() throws {
        let source = try note("S", "Kept.")
        var now = try store.type(source, replacing: NSRange(location: (text(source) as NSString).length, length: 0), with: "\n\nLater.")
        let support = try XCTUnwrap(store.support(at: place("Kept", in: now), in: now))
        now = store.resolve("S")!.file
        _ = try store.undo(now)
        XCTAssertEqual(store.line(of: support)?.text, "Kept.")
    }

    func testLinkedNotesAreThoseOneLinkAwayInEitherDirection() throws {
        let essay = try note("Essay", "[[One]]"), one = try note("One", "Mine.\n\n[[Two]]"), two = try note("Two", "Far."), back = try note("Back", "About [[Essay]].", in: .ideas)
        _ = try note("Other", "Nothing.")
        XCTAssertEqual(store.linked(with: essay).map(\.file), [one, back])
        XCTAssertEqual(store.further(from: essay).map(\.file), [two])
        XCTAssertEqual(store.linked(with: two).map(\.file), [one])
    }

    func testOnlyHisOwnLinesAreThoughts() throws {
        let file = try note("N", "https://metr.org/report/\n\n> Quoted.\n\nMine, see [[Other]].\n\n![](media/a.png)\n\n[[Other]]\n\nResponse: [[Other]]\n\n- A point\n\n## Part\n\n#topic/ai\n\n#place/reading")
        XCTAssertEqual(store.thoughts(in: file).map(\.text), ["Mine, see [[Other]].", "- A point"])
    }

    func testASentenceAboveOthersGathersThemWithThoseUnderThem() throws {
        let file = try note("E", "Intro.\n\nFirst.\n\nBetween.\n\nSecond.\n\nEnd.\n\n#place/essays")
        func support(_ words: String) throws -> Support { try XCTUnwrap(store.support(at: place(words, in: store.resolve("E")!.file), in: store.resolve("E")!.file)) }
        var done = try store.write("Both.", behind: [try support("First."), try support("Second.")], in: store.resolve("E")!.file)
        XCTAssertEqual(text(done.file), "# E\n\nIntro.\n\nBoth.\n\nFirst.\n\nSecond.\n\nBetween.\n\nEnd.\n\n#place/essays")
        done = try store.write("Top.", behind: [try support("Both."), try support("End.")], in: done.file)
        XCTAssertEqual(text(done.file), "# E\n\nIntro.\n\nTop.\n\nBoth.\n\nFirst.\n\nSecond.\n\nEnd.\n\nBetween.\n\n#place/essays")
        let body = store.note(done.file)!.page.body, depths = body.depths(named: store.names(of: done.file))
        XCTAssertEqual(store.thoughts(in: done.file).map { $0.thought.flatMap { depths[$0.id] } ?? 0 }, [0, 0, 1, 2, 2, 1, 0])
        let back = try XCTUnwrap(store.undo(done.file))
        XCTAssertEqual(text(back.file), "# E\n\nIntro.\n\nBoth.\n\nFirst.\n\nSecond.\n\nBetween.\n\nEnd.\n\n#place/essays")
    }

    func testQuotesInTheTextGoBehindTheLinesTheyBelongWith() throws {
        let file = try note("Q", "https://metr.org/report/\n\n> One.\n>\n> More.\n> [Report](https://metr.org/report/#:~:text=One)\n\nMy view of it.\n\nThey say:\n\n> Two.\n\n#topic/ai\n\n> Three.")
        let now = try store.tuckQuotes(in: file)
        XCTAssertEqual(text(now).trimmingCharacters(in: .newlines), "# Q\n\nhttps://metr.org/report/\n\nMy view of it.\n\nThey say:\n\n#topic/ai")
        let own = store.thoughts(in: now)
        XCTAssertEqual(own[0].thought?.behind, [.quote(Quote("One.\n\nMore.", title: "Report", url: URL(string: "https://metr.org/report/#:~:text=One")))])
        XCTAssertEqual(own[1].thought?.behind, [.quote(Quote("Two.", url: metr)), .quote(Quote("Three.", url: metr))])
        XCTAssertEqual(try reread(now).body, store.note(now)!.page.body)
        XCTAssertEqual(store.find("more", order: .created).map(\.file), [now])
    }

    func testAQuoteWithNothingWrittenIsKeptApart() throws {
        let now = try store.tuckQuotes(in: try note("L", "https://metr.org/report/\n\n> Alone."))
        XCTAssertEqual(try reread(now).loose, [.quote(Quote("Alone.", url: metr))])
    }

    func testReadingIsAPlace() throws {
        let file = try note("R", "x")
        let now = try store.move(file, to: .reading)
        XCTAssertEqual(store.note(now)?.place, .reading)
        XCTAssertEqual(store.listed(in: .reading, order: .created).map(\.file), [now])
        XCTAssertEqual(Place.allCases.map(\.title), ["Journal", "Reading", "Ideas", "Essays", "Lists"])
    }
}
