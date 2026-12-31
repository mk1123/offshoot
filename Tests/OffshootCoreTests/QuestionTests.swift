import XCTest
@testable import OffshootCore

final class QuestionTests: XCTestCase {
    private func note(_ text: String, _ file: String = "202401010000 A.md") -> Note { Note(file: file, page: Page(body: Content(text)), modified: Date(), created: Date(), saved: "") }

    func testAQuestionEndsWithAQuestionMark() {
        for query in ["What do I think about community?", "why write? "] { XCTAssertTrue(Question.applies(to: query), query) }
        for query in ["community", "What do I think about community", "?", "why?", "#calm what?", "[[What Are The Questions?]]"] { XCTAssertFalse(Question.applies(to: query), query) }
    }

    func testOnlyTheWritersOwnWordsAreAsked() {
        let text = """
        # Title

        > Somebody else said this.

        I agree with it.

        > [!note] Mine
        > I wrote this in a callout.

        - Their words. ([View Highlight](https://example.com))
        ![](media/a.png)

        ---
        source: https://example.com
        tags: #topic/self #place/ideas
        """
        XCTAssertEqual(Question.passages(of: note(text)).flatMap(\.sentences), ["I agree with it.", "> I wrote this in a callout."])
    }

    func testPrivateNotesAreNeverSent() {
        XCTAssertEqual(Question.passages(of: note("# Secret\n\nI want nobody to read this.\n\n#private")), [])
        XCTAssertEqual(Question.passages(of: note("---\ntags: #private\n---\n\n# Front\n\nI want nobody to read this.")), [])
    }

    func testEverySentenceIsExactlyAsInTheNote() {
        let line = "I used to think that nobody would come to a party of mine. Then I hosted one, and everybody came to it! It was good."
        let text = "# Title\n\n" + Array(repeating: line, count: 30).joined(separator: "\n\n"), passages = Question.passages(of: note(text))
        XCTAssertGreaterThan(passages.count, 5)
        XCTAssertEqual(passages.flatMap(\.sentences).filter { $0.hasPrefix("I used") }.count, 30)
        for sentence in passages.flatMap(\.sentences) { XCTAssertTrue(text.contains(sentence), sentence) }
        XCTAssertTrue(passages[0].sentences.contains("I used to think that nobody would come to a party of mine."))
    }

    func testAnswersComeOldestFirstWithTheSentenceThatAnswers() async throws {
        let old = note("# Old\n\nThe weather was fine for the whole of that day. I want to be part of a community.", "202001010000 Old.md")
        let new = note("# New\n\nMy friends are my community.", "202501010000 New.md"), other = note("# Other\n\nFonts are nice to look at.", "202301010000 Other.md")
        let passages = [new, other, old].flatMap(Question.passages)
        let send: RelatedSearch.Send = { body in
            let request = try JSONSerialization.jsonObject(with: body) as! [String: Any], state = request["state"] as! [String: Any]
            let texts = (state["passages"] as? [String: [String: String]])?.mapValues { $0["text"]! } ?? (state["quote"] as? String).map { ["quote": $0] } ?? (state["sentences"] as! [String: String]).merging(["whole": state["passage"] as! String]) { $1 }
            return (try JSONSerialization.data(withJSONObject: ["answers": texts.mapValues { ["noul": $0.contains("community") ? 0.9 : 0.1] }]), 200)
        }
        let (found, missed) = await RelatedSearch.answer("What do I think about community?", passages, send, from: Date())
        XCTAssertEqual(missed, 0)
        XCTAssertEqual(found.mapValues(\.sentence), [old.file: "I want to be part of a community.", new.file: "My friends are my community."])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-question-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for note in [old, new, other] { try note.text.write(to: folder.appendingPathComponent(note.file), atomically: true, encoding: .utf8) }
        let store = try NoteStore(folder: folder)
        XCTAssertEqual(Question.groups(matching: [], answers: found, in: store).map { $0.notes.map(\.title) }, [["Old", "New"]])
    }

    func testTheSentenceIsShownWithoutMarks() {
        func words(_ sentence: String) -> String { Question.Answer(file: "", sentence: sentence, title: "", likelihood: 1).words }
        XCTAssertEqual(words("  - I love [this place](https://example.com/a?b=1) and [[Third places]]."), "I love this place and Third places.")
        XCTAssertEqual(words("> 2. Never forget *them*."), "Never forget them.")
    }

    func testAFailureIsNotShownAsNoAnswers() async {
        let (found, missed) = await RelatedSearch.answer("What do I want?", Question.passages(of: note("# A\n\nI want to write.")), { _ in (Data(), 401) }, from: Date())
        XCTAssertTrue(found.isEmpty && missed == 1)
    }
}
