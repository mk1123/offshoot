import XCTest
@testable import OffshootCore

/// Every note has at most one topic, and the index comes from them.
final class TopicTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-topic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func store(_ notes: [String: String]) throws -> NoteStore {
        for (name, text) in notes { try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        return try NoteStore(folder: folder)
    }

    func testTheTopicsToChooseFrom() throws {
        let topics = try store(["A.md": "# A\n\n#topic/living", "B.md": "# B\n\n#topic/cooking"]).topics
        let all = Topic.choices(typed: "", current: nil, topics: topics)
        XCTAssertEqual(all.map(\.name), ["self", "living", "work", "notes", "writing", "people", "culture", "ai", "software", "world", "cooking"])
        XCTAssertEqual(all.last?.detail, "1 note")
        let current = Topic.choices(typed: "", current: "living", topics: topics)
        XCTAssertEqual(current[1].detail, "its topic now")
        XCTAssertEqual(current.last, .init(name: nil, title: "No topic", detail: "unfinished", isNew: true))
        XCTAssertEqual(Topic.choices(typed: "cook", current: nil, topics: topics).map(\.title), ["cooking", "New topic “cook”"])
        XCTAssertEqual(Topic.choices(typed: "living", current: nil, topics: topics).map(\.title), ["living"])
    }

    func testATopicGoesWhereTheNoteKeepsItsTags() {
        XCTAssertEqual(Topic.set("living", in: "# A\n\nwords\n\n---\ntags: #pinned\n"), "# A\n\nwords\n\n---\ntags: #pinned #topic/living\n")
        XCTAssertEqual(Topic.set("living", in: "---\ntags: #pinned\n---\n\n# A\n\nwords"), "---\ntags: #pinned #topic/living\n---\n\n# A\n\nwords")
        XCTAssertEqual(Topic.set("living", in: "# A\n\nwords"), "# A\n\nwords\n\n#topic/living")
    }

    func testANewTopicReplacesTheOldOne() {
        XCTAssertEqual(Topic.set("work", in: "# A\n\n---\ntags: #topic/living #pinned"), "# A\n\n---\ntags: #topic/work #pinned")
        XCTAssertEqual(Topic.set("work", in: "# A\n\n#topic/living #topic/self"), "# A\n\n#topic/work")
        XCTAssertEqual(Topic.set(nil, in: "# A\n\nwords\n\n#topic/living"), "# A\n\nwords")
    }

    func testAFinishedNoteLeavesTheInboxButItsTextStays() {
        XCTAssertEqual(Topic.set("notes", in: "# A\n\nwords\n\n#inbox"), "# A\n\nwords\n\n#topic/notes")
        XCTAssertEqual(Topic.set("notes", in: "# A\n\nI search `#literature #inbox (a OR b)` and #inbox too.\n\n---\ntags: #inbox\n"),
                       "# A\n\nI search `#literature #inbox (a OR b)` and #inbox too.\n\n---\ntags: #topic/notes\n")
    }

    func testOnlyAWholeTagIsATopic() {
        XCTAssertEqual(Topic.name(in: "tags: #Topic/Living"), "living")
        for text in ["about topics", "`#topic/living`", "x#topic/living", "#topic/", "#topic/a/b"] { XCTAssertNil(Topic.name(in: text), text) }
        XCTAssertEqual(Topic.clean("  Side Projects! "), "side-projects")
        XCTAssertNil(Topic.clean(" ! "))
    }

    func testTheIndexListsEveryNoteOnceWithUnfinishedNotesFirst() throws {
        let store = try store(["202001010000 Old.md": "# Old\n\n#topic/world", "202101010000 Mid.md": "# Mid\n\n#topic/self", "202201010000 New.md": "# New\n\n#topic/self",
                               "202301010000 Loose.md": "# Loose\n\nwords", "202401010000 Mine.md": "# Mine\n\n#topic/cooking"])
        XCTAssertEqual(store.byTopic(order: .created).map { [$0.title ?? ""] + $0.notes.map(\.title) },
                       [["No topic yet", "Loose"], ["self", "New", "Mid"], ["world", "Old"], ["cooking", "Mine"]])
        XCTAssertEqual(store.topics.map { "\($0.name) \($0.count)" }, ["self 2", "world 1", "cooking 1"])
    }

    func testAPlaceIsGroupedWithoutTheNotesOfOtherPlaces() throws {
        let store = try store(["A.md": "# A\n\n#topic/self", "B.md": "# B\n\n#topic/self #place/ideas", "C.md": "# C\n\n#topic/ai #place/ideas", "D.md": "# D\n\n#place/ideas"])
        XCTAssertEqual(store.byTopic(in: .ideas, order: .created).map { [$0.title ?? ""] + $0.notes.map(\.title) }, [["No topic yet", "D"], ["self", "B"], ["ai", "C"]])
        XCTAssertEqual(store.byTopic(in: .lists, order: .created).count, 0)
    }

    func testPinnedNotesAreAGroupOfTheirOwnAboveTheOthers() throws {
        let store = try store(["202001010000 A.md": "# A\n\n#topic/self #pinned", "202101010000 B.md": "# B\n\n#topic/self", "202201010000 C.md": "# C\n\nwords", "202301010000 D.md": "# D\n\n#pinned", "202401010000 E.md": "# E\n\n#place/ideas"])
        func groups(_ listing: Listing, byTopic: Bool) -> [[String]] { store.groups(in: listing, byTopic: byTopic, order: .created).map { [$0.title ?? "-"] + $0.notes.map(\.title) } }
        XCTAssertEqual(groups(.place(.journal), byTopic: true), [["Pinned", "D", "A"], ["No topic yet", "C"], ["self", "B"]])
        XCTAssertEqual(groups(.place(.journal), byTopic: false), [["Pinned", "D", "A"], ["Notes", "C", "B"]])
        XCTAssertEqual(groups(.all, byTopic: false), [["Pinned", "D", "A"], ["Notes", "E", "C", "B"]], "all notes have the pinned ones of every place")
        XCTAssertEqual(groups(.all, byTopic: true), [["Pinned", "D", "A"], ["No topic yet", "E", "C"], ["self", "B"]])
        XCTAssertEqual(groups(.place(.ideas), byTopic: false), [["-", "E"]], "a note pinned in Journal is not in Ideas, and without pinned notes there are no headings")
    }

    func testRenamingATopicChangesEveryNoteAndKeepsTheirDates() throws {
        var store = try store(["A.offshoot": "# A\n\n#topic/ai", "B.offshoot": "# B\n\n#topic/ai\n", "C.offshoot": "# C\n\n#topic/aims", "D.offshoot": "# D\n\n#topic/software"])
        let old = Date(timeIntervalSince1970: 1_600_000_000)
        for name in ["A", "B", "C", "D"] { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: folder.appendingPathComponent(name + ".offshoot").path) }
        store = try NoteStore(folder: folder)
        XCTAssertEqual(try store.renameTopic("ai", to: "software"), 2)
        try store.save()
        store = try NoteStore(folder: folder)
        XCTAssertEqual(store.topics.map { "\($0.name) \($0.count)" }, ["software 3", "aims 1"])
        XCTAssertEqual(store.note("B.offshoot")?.text, "# B\n\n#topic/software\n")
        for name in ["A", "B", "C", "D"] { XCTAssertEqual(store.note(name + ".offshoot")?.modified, old, name) }
        _ = try store.update("A.offshoot", text: "# A\n\nmore\n\n#topic/software")
        try store.save()
        XCTAssertGreaterThan(try XCTUnwrap(NoteStore(folder: folder).note("A.offshoot")).modified, old, "an edit still counts")
    }
}
