import XCTest
@testable import OffshootCore

final class IterationTests: XCTestCase {
    private var folder: URL!
    private var store: NoteStore!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-iteration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# Fulfillment\n\nTalk with a friend:\n- For bakers, they start early\n    - I never do that.\n- What do I make?\n    - I enjoy bread that takes all day\n\n#topic/self".write(to: folder.appendingPathComponent("Fulfillment.offshoot"), atomically: true, encoding: .utf8)
        try "# Anthropic\n\nHow do people spend their free time?\n\n#topic/ai".write(to: folder.appendingPathComponent("Anthropic.offshoot"), atomically: true, encoding: .utf8)
        store = try NoteStore(folder: folder)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func points(_ file: String) -> String { store.note(file)!.page[.points].text }
    private func place(_ words: String, _ part: Part, _ file: String) -> NSRange { (store.note(file)!.page[part].text as NSString).range(of: words) }
    private func isCrossed(_ words: String, _ file: String) -> Bool { store.note(file)!.page.isCrossed(place(words, .points, file)) }
    private func write(_ words: String, from point: String, in file: String) throws {
        let numbers = try store.number(place(point, .points, file), in: file), start = store.note(file)!.page.body.writingRange
        let end = NSMaxRange(start), lead = start.length == 0 ? "" : "\n\n"
        _ = try store.type(file, replacing: NSRange(location: end, length: 0), with: lead + words)
        _ = try store.tie(numbers, at: end + (lead as NSString).length, in: file)
    }

    // MARK: Starting

    func testStartingLeavesTheNotesAsTheyAreAndCopiesTheirWriting() throws {
        let old = try String(contentsOf: folder.appendingPathComponent("Fulfillment.offshoot"), encoding: .utf8)
        let draft = try XCTUnwrap(store.startDraft(from: ["Fulfillment.offshoot", "Anthropic.offshoot"]))
        XCTAssertEqual(draft.place, .essays)
        XCTAssertTrue(points(draft.file).contains("- For bakers, they start early\n    - I never do that."))
        XCTAssertTrue(points(draft.file).contains("free time?"))
        XCTAssertTrue(points(draft.file).contains("[[Fulfillment]]") && points(draft.file).contains("[[Anthropic]]"))
        XCTAssertFalse(points(draft.file).contains("#topic"))
        XCTAssertEqual(store.note(draft.file)!.page.body.writing.text, "")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Fulfillment.offshoot"), encoding: .utf8), old)
        XCTAssertNotNil(store.note("Anthropic.offshoot"))
    }

    func testTheTopicIsKeptWhenAllNotesShareIt() throws {
        XCTAssertEqual(try store.startDraft(from: ["Fulfillment.offshoot"])?.topic, "self")
    }

    func testPointsAreOnDiskAfterARestart() throws {
        let file = try XCTUnwrap(store.startDraft(from: ["Fulfillment.offshoot"])).file
        try write("I kept the craft.", from: "I never do that.", in: file)
        try store.save()
        let page = store.note(file)!.page
        store = try NoteStore(folder: folder)
        XCTAssertEqual(store.note(file)?.page, page)
        XCTAssertTrue(isCrossed("I never do that.", file))
    }

    // MARK: Crossing out

    func testWritingFromAPointCrossesItOutAndDeletingTheParagraphBringsItBack() throws {
        let file = try XCTUnwrap(store.startDraft(from: ["Fulfillment.offshoot"])).file
        try write("I kept the craft.", from: "I never do that.", in: file)
        XCTAssertTrue(isCrossed("I never do that.", file))
        XCTAssertFalse(isCrossed("What do I make?", file))
        _ = try store.type(file, replacing: place("I kept the craft.", .body, file), with: "")
        XCTAssertFalse(isCrossed("I never do that.", file))
    }

    func testUndoBringsAPointBackWithItsParagraph() throws {
        let file = try XCTUnwrap(store.startDraft(from: ["Fulfillment.offshoot"])).file
        try write("I kept the craft.", from: "I never do that.", in: file)
        _ = try store.undo(file)
        XCTAssertFalse(isCrossed("I never do that.", file))
    }

    func testAParagraphKnowsItsPointsWhileItIsRewritten() throws {
        let file = try XCTUnwrap(store.startDraft(from: ["Fulfillment.offshoot"])).file
        try write("I kept the craft.", from: "I never do that.", in: file)
        _ = try store.type(file, replacing: place("kept", .body, file), with: "never lost")
        let page = store.note(file)!.page
        XCTAssertEqual(page[.points].ranges(of: page.body.numbers(at: place("craft", .body, file))), [place("    - I never do that.", .points, file)])
    }

    func testCrossingOutByHandAndBack() throws {
        let file = try XCTUnwrap(store.startDraft(from: ["Fulfillment.offshoot"])).file
        _ = try store.crossOut(place("What do I make?", .points, file), in: file)
        XCTAssertTrue(isCrossed("What do I make?", file))
        _ = try store.crossOut(place("What do I make?", .points, file), in: file)
        XCTAssertFalse(isCrossed("What do I make?", file))
        try write("I kept the craft.", from: "I never do that.", in: file)
        _ = try store.crossOut(place("I never do that.", .points, file), in: file)
        XCTAssertFalse(isCrossed("I never do that.", file), "a point crossed out by a paragraph can be brought back by hand")
        XCTAssertTrue(store.note(file)!.text.contains("I kept the craft."))
    }

    // MARK: Publishing and the next draft

    func testOnlyTheDraftIsPublished() throws {
        let file = try XCTUnwrap(store.startDraft(from: ["Fulfillment.offshoot"])).file
        try write("I kept the craft.", from: "I never do that.", in: file)
        let site = Site(folder: folder.appendingPathComponent("site"))
        let proposal = try site.propose(file, from: store)
        XCTAssertEqual(proposal.text, "I kept the craft.")
        XCTAssertFalse(try XCTUnwrap(store.markdown(file)).contains("bakers"))
    }

    func testTheNextDraftIsWrittenFromThisOne() throws {
        let file = try XCTUnwrap(store.startDraft(from: ["Fulfillment.offshoot"])).file
        XCTAssertNil(try store.startNextDraft(file), "there is nothing to go on from")
        try write("I kept the craft.", from: "I never do that.", in: file)
        XCTAssertNotNil(try store.startNextDraft(file))
        let page = store.note(file)!.page
        XCTAssertEqual(page[.points].text, "I kept the craft.")
        XCTAssertEqual(page.body.writing.text, "")
        XCTAssertEqual(store.note(file)?.place, .essays)
        XCTAssertEqual(store.note(file)?.topic, "self")
        XCTAssertFalse(isCrossed("I kept the craft.", file))
        _ = try store.showRound(0, of: file)
        XCTAssertTrue(isCrossed("I never do that.", file))
        XCTAssertTrue(points(file).contains("bakers"))
        _ = try store.undo(file)
        XCTAssertEqual(store.note(file)!.page.body.writing.text, "I kept the craft.")
    }

    /// Whatever is typed on either side, the file holds exactly what is shown, and undoing everything gives back the start.
    func testAnyEditingSurvivesTheFileAndUndo() throws {
        for seed in 1...30 {
            var random = Seeded(state: UInt64(seed))
            let file = try XCTUnwrap(store.startDraft(from: ["Fulfillment.offshoot", "Anthropic.offshoot"])).file
            let start = store.note(file)!.page
            var done: [String] = []
            for _ in 0..<60 {
                let part: Part = Bool.random(using: &random) ? .body : .points
                let text = store.note(file)!.page[part].text as NSString
                // The title stays, because changing it renames the file.
                let first = part == .body ? min(Markdown.bodyStart(of: text as String), text.length) : 0
                let at = text.rangeOfComposedCharacterSequences(for: NSRange(location: Int.random(in: first...text.length, using: &random), length: 0)).location
                let range = NSRange(location: at, length: min(Int.random(in: 0...12, using: &random), text.length - at))
                switch Int.random(in: 0..<6, using: &random) {
                case 0: _ = try store.crossOut(range, in: file); done.append("cross out \(range)")
                case 1: _ = try store.moveLines(range, up: Bool.random(using: &random), part: part, in: file); done.append("move \(part) \(range)")
                case 2:
                    let points = store.note(file)!.page[.points].text as NSString
                    let numbers = try store.number(NSRange(location: Int.random(in: 0...points.length, using: &random), length: 0), in: file)
                    if !numbers.isEmpty, part == .body { _ = try store.tie(numbers, at: at, in: file); done.append("tie \(numbers) at \(at)") }
                default:
                    let words = ["a", " word", "\n", "\n\n", "", "- "].randomElement(using: &random)!
                    _ = try store.type(file, part: part, replacing: range, with: words); done.append("type \(words.debugDescription) over \(part) \(range)")
                }
                let page = store.note(file)!.page, read = PageFile.read(PageFile.write(page))
                XCTAssertEqual(read, page, "seed \(seed): \(done.suffix(4))")
                if read != page { return }
            }
            for _ in 0..<200 where store.canUndo(file) { _ = try store.undo(file) }
            XCTAssertEqual(store.note(file)!.page.body.text, start.body.text, "seed \(seed)")
            XCTAssertEqual(store.note(file)!.page[.points].text, start[.points].text, "seed \(seed)")
            try store.trash(file)
        }
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state &+= 0x9E3779B97F4A7C15; var z = state; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
    }

    // MARK: Moving lines

    /// What happened to Home: the app started again after "I", and the rest was typed outside the new version.
    func testAVersionOfWholeLinesTakesInWhatIsTypedAtItsEndLater() throws {
        try "# H\n\n{=One line.\n\nAnother.|*I=}\n\n#pinned".write(to: folder.appendingPathComponent("H.offshoot"), atomically: true, encoding: .utf8)
        try "# P\n\n{=A whole line.|*New line.=}\n\nNext.".write(to: folder.appendingPathComponent("P.offshoot"), atomically: true, encoding: .utf8)
        try "# W\n\nA {=small|*tiny=} word".write(to: folder.appendingPathComponent("W.offshoot"), atomically: true, encoding: .utf8)
        let store = try NoteStore(folder: folder)
        func type(_ file: String, _ words: [String]) throws -> [String] {
            for word in words { let body = store.note(file)!.page.body; _ = try store.type(file, replacing: NSRange(location: NSMaxRange(body.spans[0].range), length: 0), with: word) }
            let body = store.note(file)!.page.body
            return [(body.text as NSString).substring(with: body.spans[0].range), body.text]
        }
        XCTAssertEqual(try type("H.offshoot", ["'", "m", " ", "here.", "\n", "\n", "More"]), ["I'm here.\n\nMore", "# H\n\nI'm here.\n\nMore\n\n#pinned"])
        XCTAssertEqual(try type("P.offshoot", [" ", "And more."])[0], "New line. And more.")
        XCTAssertEqual(try type("W.offshoot", [" x"])[0], "tiny", "a word stays a word")
    }

    /// The app crashed drawing a version that stuck out of the one around it, after Return where both start.
    func testVersionsInsideVersionsStayInsideWhereverSomethingIsTyped() throws {
        let files = ["# H\n{={={=One line.\n\nAnother.|*Three words here=}|*Now.=} More.|*{=small|*{=Long line.\nTwo.|*I'm a=} human=} here.\n\nMore=}\n\n#pinned",
                     "# H\n\n{={={=a|*b=}|*c=}|A whole line.|*{=x|*{=One line.\nTwo.|*y=}=}=}\n", "{~{=A line.\nB.|*{=q|*{=Two words|*r=}=}=}~} end"]
        for (number, file) in files.enumerated() {
            try file.write(to: folder.appendingPathComponent("N\(number).offshoot"), atomically: true, encoding: .utf8)
        }
        let store = try NoteStore(folder: folder)
        for number in files.indices {
            let content = store.note("N\(number).offshoot")!.page.body, text = content.text as NSString
            for place in 0...text.length { for typed in ["\n", " ", "a", "I am.\n"] {
                let after = Content.moved(content.spans, replacing: NSRange(location: place, length: 0), in: text, with: typed as NSString)
                XCTAssertEqual(after.count, content.spans.count)
                for (index, outer) in content.spans.enumerated() { for inner in content.spans.indices where inner > index && NSUnionRange(outer.range, content.spans[inner].range) == outer.range {
                    XCTAssertEqual(NSUnionRange(after[index].range, after[inner].range), after[index].range, "note \(number), \(typed.debugDescription) at \(place)")
                } }
            } }
        }
    }

    private func moved(_ text: String, _ words: String, up: Bool) throws -> String? {
        try text.write(to: folder.appendingPathComponent("Move.offshoot"), atomically: true, encoding: .utf8)
        store = try NoteStore(folder: folder)
        let range = place(words, .body, "Move.offshoot")
        guard let done = try store.moveLines(range, up: up, part: .body, in: "Move.offshoot") else { return nil }
        let now = store.note(done.file)!.text
        XCTAssertTrue((now as NSString).substring(with: done.range).contains(words))
        return now
    }

    func testAnItemMovesWithWhatIsUnderIt() throws {
        XCTAssertEqual(try moved("# M\n\n- A\n    - a1\n- B\n    - b1\n- C", "B", up: true), "# M\n\n- B\n    - b1\n- A\n    - a1\n- C")
        XCTAssertEqual(try moved("# M\n\n- A\n    - a1\n- B\n    - b1\n- C", "A", up: false), "# M\n\n- B\n    - b1\n- A\n    - a1\n- C")
        XCTAssertEqual(try moved("# M\n\n- A\n    - a1\n    - a2", "a2", up: true), "# M\n\n- A\n    - a2\n    - a1")
    }

    func testAnItemStaysUnderItsParent() throws {
        XCTAssertNil(try moved("# M\n\n- A\n    - a1\n- B", "a1", up: true))
        XCTAssertNil(try moved("# M\n\n- A\n    - a1\n- B", "a1", up: false))
        XCTAssertNil(try moved("# M\n\n- A\n- B", "A", up: true))
    }

    func testAnItemMovesPastAHeadingIntoTheNextGroup() throws {
        XCTAssertEqual(try moved("# M\n\n- A\n- B\n\n## Two\n\n- C", "B", up: false), "# M\n\n- A\n\n## Two\n\n- B\n- C")
        XCTAssertEqual(try moved("# M\n\n- A\n\n## Two\n\n- B\n- C", "B", up: true), "# M\n\n- A\n- B\n\n## Two\n\n- C")
    }

    func testParagraphsStayApart() throws {
        XCTAssertEqual(try moved("# M\n\nOne.\n\nTwo.\n\nThree.", "Two.", up: true), "# M\n\nTwo.\n\nOne.\n\nThree.")
        XCTAssertEqual(try moved("# M\n\nOne.\n\nTwo.\n\nThree.", "Two.", up: false), "# M\n\nOne.\n\nThree.\n\nTwo.")
    }

    func testNumbersFollowOnAndTagsStayLast() throws {
        XCTAssertEqual(try moved("# M\n\n1. A\n2. B\n3. C", "C", up: true), "# M\n\n1. A\n2. C\n3. B")
        XCTAssertNil(try moved("# M\n\nOne.\n\nTwo.\n\n#topic/self", "Two.", up: false))
    }

    /// Whatever moves, no words, versions or crossed-out points are lost, and moving back restores the text.
    func testMovingLosesNothing() throws {
        let file = try XCTUnwrap(store.startDraft(from: ["Fulfillment.offshoot", "Anthropic.offshoot"])).file
        try write("I kept the craft.", from: "I never do that.", in: file)
        _ = try store.crossOut(place("What do I make?", .points, file), in: file)
        func words() -> [String] { points(file).split(whereSeparator: \.isWhitespace).map(String.init).sorted() }
        let before = words()
        for _ in 0..<400 {
            let length = (points(file) as NSString).length, at = Int.random(in: 0...length)
            if Bool.random() { _ = try store.moveLines(NSRange(location: at, length: min(Int.random(in: 0...30), length - at)), up: Bool.random(), part: .points, in: file) }
            else { _ = try store.moveLines(at: NSRange(location: at, length: 0), near: Int.random(in: 0...length), part: .points, in: file) }
            XCTAssertEqual(words(), before, points(file))
            XCTAssertTrue(isCrossed("I never do that.", file) && isCrossed("What do I make?", file), points(file))
            XCTAssertFalse(points(file).contains("\n\n\n\n"), points(file))
            if words() != before { return }
        }
    }
}
