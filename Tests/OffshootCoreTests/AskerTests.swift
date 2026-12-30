import XCTest
@testable import OffshootCore

final class AskerTests: XCTestCase {
    func testTheLineIsTheSelectionOrTheLastOneWithWords() {
        let text = "# A\n\nOne thing.\n\n- \n"
        XCTAssertEqual(Asker.line(at: NSRange(location: 7, length: 0), in: text), "One thing.")
        XCTAssertEqual(Asker.line(at: NSRange(location: (text as NSString).length, length: 0), in: text), "One thing.", "an empty line asks about the one above")
        XCTAssertEqual(Asker.line(at: NSRange(location: 5, length: 3), in: text), "One")
        XCTAssertNil(Asker.line(at: NSRange(location: 0, length: 0), in: ""))
    }

    func testWhatIsSent() async throws {
        let asker = Asker(key: { "secret" }) { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "secret")
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any], words = ((body["messages"] as! [[String: Any]])[0]["content"] as! String)
            XCTAssertEqual(body["model"] as? String, "claude-opus-5-6")
            XCTAssertTrue(words.contains("The whole note.") && words.contains("<line>\nThis line.\n</line>") && words.contains("Why this?"))
            XCTAssertFalse(String(decoding: request.httpBody!, as: UTF8.self).contains("secret"))
            return (Data(#"{"content":[{"type":"thinking","thinking":""},{"type":"text","text":" What changed? "}]}"#.utf8), 200)
        }
        let question = try await asker.ask(note: "The whole note.", line: "This line.", asked: ["Why this?"])
        XCTAssertEqual(question, "What changed?")
    }

    func testFailuresSayWhatToDo() async {
        func failure(_ key: String?, _ body: String, _ status: Int) async -> Asker.Failure? {
            do { _ = try await Asker(key: { key }) { _ in (Data(body.utf8), status) }.ask(note: "", line: ""); return nil } catch { return error as? Asker.Failure }
        }
        let (none, wrong, busy, credit) = (await failure(nil, "", 200), await failure("k", "", 401), await failure("k", "", 529), await failure("k", #"{"error":{"message":"Your credit balance is too low"}}"#, 400))
        XCTAssertEqual([none, wrong, busy, credit], [.noKey, .wrongKey, .busy, .refused("Claude answered: Your credit balance is too low")])
    }
}
