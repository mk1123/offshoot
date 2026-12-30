import XCTest
@testable import OffshootCore

/// Pins, backlinks and links from other apps.
final class ListTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-list-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func store(_ notes: [String: String]) throws -> NoteStore {
        for (name, text) in notes { try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        return try NoteStore(folder: folder)
    }

    func testPinnedNotesComeFirstInEveryOrderButNotInASearch() throws {
        let store = try store(["202001010000 Old.md": "# Old\n\nwords", "202101010000 Middle.md": "# Middle\n\nwords", "202201010000 New.md": "# New\n\nwords"])
        _ = try store.toggle(tag: Tag.pinned, on: "202001010000 Old.md")
        XCTAssertEqual(store.listed("", order: .created).map(\.title), ["Old", "New", "Middle"])
        _ = try store.update("202101010000 Middle.md", text: "# Middle\n\nmore words")
        XCTAssertEqual(store.listed("", order: .modified).first?.title, "Old")
        XCTAssertEqual(store.listed("words", order: .created).map(\.title), ["New", "Middle", "Old"])
    }

    func testPinningAndUnpinningLeavesTheNoteAsItWas() throws {
        for text in ["# A\n\nwords\n", "# A\n\nwords", "# A\n\nwords\n\n#inbox\n", "---\ntags: #one\n---\n\n# A\n\nwords", "# A\n\n"] {
            let pinned = Tag.added(Tag.pinned, to: text)
            XCTAssertTrue(Tag.isOn(pinned, Tag.pinned))
            XCTAssertEqual(Tag.removed(Tag.pinned, from: pinned), text)
        }
        XCTAssertEqual(Tag.added(Tag.pinned, to: "# A\n\nwords\n\n#inbox"), "# A\n\nwords\n\n#inbox #pinned")
        XCTAssertFalse(Tag.isOn("about #pinned-posts and x#pinned", Tag.pinned))
        XCTAssertEqual(Tag.removed(Tag.pinned, from: "tags: #one #pinned #two"), "tags: #one #two")
    }

    func testMarkdownForOtherAppsKeepsWhatIsBold() throws {
        let store = try store(["A.md": "# A\n\n*Bold* and _italic_, **older** `*code*` 2 * 3 * 4 https://a.com/*x*/y\n\n***\n\n* item *one*\n\n```\n*code*\n```\n", "B.md": "# B\n\nSome _slanted_ and *strong* words in file_name_here"])
        XCTAssertEqual(store.markdown("A.md"), "# A\n\n**Bold** and _italic_, **older** `*code*` 2 * 3 * 4 https://a.com/*x*/y\n\n***\n\n* item **one**\n\n```\n*code*\n```\n")
        XCTAssertEqual(store.note("B.md")?.preview, "Some slanted and strong words in file_name_here")
    }

    func testBacklinksAreTheNotesThatLinkByTitleOrID() throws {
        let store = try store([
            "202001010000 Target.md": "---\nuid: [[202001010000]]\n---\n\n# Target\n",
            "202101010000 By title.md": "# By title\n\nCalm comes from [[Target]], and from [[202201010000]].\n\nAgain [[target]].",
            "202201010000 By ID.md": "# By ID\n\n1. [[202001010000]]\n",
            "202301010000 Unrelated.md": "# Unrelated\n\nTarget, without a link.",
        ])
        let target = try XCTUnwrap(store.note("202001010000 Target.md"))
        XCTAssertEqual(store.backlinks(to: target.file).map(\.title), ["By ID", "By title"])
        let text = try XCTUnwrap(store.note("202101010000 By title.md")).text
        XCTAssertEqual(store.links(to: target, in: text).map { (text as NSString).substring(with: $0) }, ["[[Target]]", "[[target]]"])
        XCTAssertEqual(store.listed("[[Target]]", order: .created).map(\.title), ["Target", "By ID", "By title"], "the note itself comes first, so that stepping down reaches every link")
    }

    func testALinkFromAnotherAppSurvivesEditingAndRenaming() throws {
        var store = try store(["202001010000 Old.md": "# Old\n", "Named.offshoot": "# Named\n\nwords", "Other.offshoot": "# Other\n"])
        XCTAssertEqual(store.appLink(for: "202001010000 Old.md")?.absoluteString, "offshoot://note/202001010000")
        let link = try XCTUnwrap(store.appLink(for: "Named.offshoot"))
        _ = try store.update("Named.offshoot", text: "# Named\n\nother words")
        try store.save()
        _ = try store.rename("Named.offshoot", to: "Renamed")
        try store.save()
        store = try NoteStore(folder: folder)
        XCTAssertEqual(store.note(for: link)?.title, "Renamed")
        XCTAssertNil(store.note(for: URL(string: "offshoot://note/20200101000000000")!))
        XCTAssertNil(store.appLink(for: store.createDraft().file))
    }
}
