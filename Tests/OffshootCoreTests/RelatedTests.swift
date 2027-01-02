import XCTest
@testable import OffshootCore

final class RelatedTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-related-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }
    private func store(_ notes: [String: String]) throws -> NoteStore {
        for (name, text) in notes { try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        return try NoteStore(folder: folder)
    }

    func testPrivateNotesAreNeverSent() throws {
        let store = try store(["Open.md": "# Open\n\nwords", "Secret.md": "# Secret\n\nwords\n\n#private", "Front.md": "---\ntags: #private\n---\n\n# Front\n\nwords"])
        let passages = Related.passages(of: store.find("", order: .created))
        XCTAssertEqual(passages.map(\.file), ["Open.md"])
        let sent = String(decoding: try Related.body("a search", passages), as: UTF8.self)
        XCTAssertFalse(sent.contains("Secret") || sent.contains("Front"))
    }

    func testOnlySearchesInWordsAreAsked() {
        for query in ["notes related to AI", "travel", "ai"] { XCTAssertTrue(Related.applies(to: query), query) }
        for query in ["", "a", "#calm", "[[Letters]]", "calm OR music", "\"exact words\"", "paulgraham.com", "202408010138"] { XCTAssertFalse(Related.applies(to: query), query) }
    }

    func testMetadataIsLeftOutAndAddressesKeepTheirWords() {
        let (text, tags) = Related.plain("---\nuid: 1\n---\n\n# Links\n\nSee [this](https://www.example.com/teaching-machines?x=1) and [[202001010000]]. #ai\n\n![](media/a.png)\n---\nuid: [[202001010000]]\ntags: #tools")
        XCTAssertEqual(text, "# Links See this (example com teaching machines) and . #ai")
        XCTAssertEqual(tags, "#ai #tools")
        for end in ["tags: #tools", "publish: true\ntags: #tools"] { XCTAssertEqual(Related.plain("# Links\n\nWords.\n\n---\n" + end).text, "# Links Words.") }
    }

    func testEveryPassageIsAskedOnceAndLongNotesAreReadToTheEnd() throws {
        let long = (1...9000).map { "w\($0)" }.joined(separator: " ")
        var notes = ["Long.md": "# Long\n\n\(long)"]
        for number in 1...9 { notes["Note \(number).md"] = "# Note \(number)\n\nwords" }
        let passages = Related.passages(of: try store(notes).find("", order: .created))
        XCTAssertEqual(passages.count, 9 + 6)
        XCTAssertTrue(passages.contains { $0.text.hasSuffix("w9000") })
        let requests = Related.requests(passages)
        XCTAssertEqual(requests.flatMap { $0 }.count, passages.count)
        XCTAssertTrue(requests.allSatisfy { $0.count <= 4 })
        XCTAssertTrue(passages.allSatisfy { passage in requests.flatMap { $0 }.filter { $0 == passage }.count == 1 })
    }

    func testANoteCountsAsMuchAsItsBestPassageAndTextMatchesAreNotRepeated() throws {
        let store = try store(["A.md": "# A\n\n" + String(repeating: "word ", count: 700), "B.md": "# B", "C.md": "# C", "D.md": "# D", "E.md": "# E"])
        let a = Related.passages(of: [store.note("A.md")!])
        XCTAssertEqual(Related.answers(Data(#"{"answers":{"note_1":{"type":"noul","noul":0.2},"note_2":{"type":"noul","noul":0.9}}}"#.utf8), to: a), ["A.md": 0.9])
        XCTAssertNil(Related.answers(Data("busy".utf8), to: a))
        let groups = Related.groups("B", matching: [store.note("B.md")!], answers: [:], in: store)
        XCTAssertEqual(groups.map(\.title), [nil])
        let found = Related.groups("bb", matching: [], answers: ["A.md": 0.9, "B.md": 0.99, "C.md": 0.6, "D.md": 0.95, "E.md": 0.3], in: store)
        XCTAssertEqual(found.map(\.title), ["Related", "Possibly related"])
        XCTAssertEqual(found.map { $0.notes.map(\.title) }, [["B", "D", "A"], ["C"]])
    }

    func testNotesThatHoldTheIdeaComeFirstAndOnce() throws {
        let store = try store(["A.md": "# A", "B.md": "# B", "C.md": "# C"]), thought = "rain makes me calm"
        let groups = Related.groups(thought, matching: [], answers: ["A.md": 0.95, "B.md": 0.9], ideas: ["B.md": 0.8, "C.md": 0.3], in: store)
        XCTAssertEqual(groups.map(\.title), ["Same idea", "Related"])
        XCTAssertEqual(groups.map { $0.notes.map(\.title) }, [["B"], ["A"]])
    }

    func testOnlyAThoughtIsCheckedAgainstIdeas() throws {
        let passages = Related.passages(of: try store(["A.md": "# A"]).find("", order: .created))
        for (query, asks) in [("rain makes me calm", true), ("rain", false), ("walking in the rain?", false)] {
            XCTAssertEqual(String(decoding: try Related.body(query, passages), as: UTF8.self).contains("idea_1"), asks, query)
        }
    }

    func testANewNoteStartsWithLinksToTheNotesChosen() throws {
        let store = try store(["A.md": "# A", "B.md": "# B"]), (note, caret) = try store.create(title: "Rain makes me calm", linkingTo: ["B.md", "A.md"])
        XCTAssertEqual(note.text, "# Rain makes me calm\n\n[[B]]\n[[A]]\n\n")
        XCTAssertEqual(caret, (note.text as NSString).length)
        XCTAssertEqual(store.backlinks(to: "A.md").map(\.title), ["Rain makes me calm"])
    }

    func testLettersInsideOtherWordsComeLast() throws {
        let store = try store(["Said.md": "# Said\n\nShe said so.", "Rain.md": "# Rain\n\nIt rained.", "Tools.md": "# Tools\n\nMy AI tools.", "Robots.md": "# Robots\n\nMachines that think."])
        let matching = store.find("ai", order: .created)
        XCTAssertEqual(Set(matching.map(\.title)), ["Said", "Rain", "Tools"])
        let groups = Related.groups("ai", matching: matching, answers: ["Robots.md": 0.9, "Tools.md": 0.95, "Rain.md": 0.6], in: store)
        XCTAssertEqual(groups.map(\.title), [nil, "Related", "Possibly related", "Inside other words"])
        XCTAssertEqual(groups.map { $0.notes.map(\.title) }, [["Tools"], ["Robots"], ["Rain"], ["Said"]])
        XCTAssertEqual(Related.groups("too", matching: store.find("too", order: .created), answers: [:], in: store).map(\.title), [nil], "the start of a word is a match")
    }
}

/// When and how the service is asked, with a stand-in for it.
final class RelatedSearchTests: XCTestCase {
    private final class Service: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var searches: [String] = []
        /// Decides the reply to the nth request about a search.
        var reply: (Int) -> (status: Int, delay: Double) = { _ in (200, 0) }
        func send(_ body: Data) async throws -> (Data, Int) {
            let state = (try JSONSerialization.jsonObject(with: body) as! [String: Any])["state"] as! [String: Any]
            let notes = state["notes"] as! [String: [String: String]]
            let answer = lock.withLock { searches.append(state["search"] as! String); return reply(searches.count) }
            try await Task.sleep(for: .seconds(answer.delay))
            let answers = notes.mapValues { ["type": "noul", "noul": $0["text"]!.contains("sea") ? 0.9 : 0.1] as [String: Any] }
            return (try JSONSerialization.data(withJSONObject: ["answers": answers]), answer.status)
        }
    }

    private func notes(_ count: Int) -> [Note] {
        (0..<count).map { Note(file: "\($0).md", page: Page(body: Content($0 == 3 ? "the sea" : "words")), modified: Date(), created: Date(), saved: "") }
    }

    private func run(_ service: Service, _ typed: [String], notes count: Int = 10) -> RelatedSearch {
        let search = RelatedSearch(send: service.send), done = expectation(description: "results")
        search.onChange = { done.fulfill() }
        for text in typed { search.search(text) { notes(count) } }
        wait(for: [done], timeout: 4)
        return search
    }

    func testOnlyTheLastThingTypedIsAsked() {
        let service = Service(), search = run(service, ["wat", "wate", "water"])
        XCTAssertEqual(Set(service.searches), ["water"])
        XCTAssertEqual(service.searches.count, 3, "ten notes, four in each request")
        XCTAssertEqual(search.answers.filter { $0.value > 0.7 }.map(\.key), ["3.md"])
        XCTAssertEqual(search.state, .done)
    }

    func testABusyServiceIsAskedAgain() {
        let service = Service()
        service.reply = { ($0 <= 2 ? 429 : 200, 0) }
        XCTAssertEqual(run(service, ["water"]).state, .done)
        XCTAssertEqual(service.searches.count, 5)
    }

    func testResultsComeWithinTheLimitWithWhatArrived() {
        let service = Service()
        service.reply = { (200, $0 == 1 ? 30 : 0) }
        let search = run(service, ["water"])
        XCTAssertEqual(search.state, .partial)
        XCTAssertFalse(search.answers.isEmpty)
        XCTAssertLessThan(search.duration, 1.6)
    }

    func testAFailureIsReportedAndARefusalIsNotRepeated() {
        let service = Service()
        service.reply = { _ in (401, 0) }
        XCTAssertEqual(run(service, ["water"]).state, .failed)
        XCTAssertEqual(service.searches.count, 3)
    }

    func testClearingStopsTheSearch() {
        let service = Service(), search = RelatedSearch(send: service.send)
        search.search("water") { notes(4) }
        search.clear()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertTrue(service.searches.isEmpty && search.state == .idle)
    }
}
