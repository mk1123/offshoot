import XCTest
import ImageIO
@testable import OffshootCore

final class SiteTests: XCTestCase {
    private var root: URL!
    private var store: NoteStore!
    private var site: Site!
    private var notes: URL { root.appendingPathComponent("notes") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-site-test-\(UUID().uuidString)")
        site = Site(folder: root.appendingPathComponent("site"))
        for folder in [notes, root.appendingPathComponent("site/notes")] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try note("202408111514 My anti-lists.md", "# My Anti-lists\n\n1. My Anti-projects [[202408111518]]\n2. My [[Anti-resume]]\n3. [[202408122320 Anti-travel guide]]\n\n---\nuid: [[202408111514]]\npublish: true\ntags: #favorites\n")
        try note("202408111518 Anti-projects.md", "# Anti-projects\n\nA writing tool.\n")
        try note("202408122319 Anti-resume.md", "# Anti-resume\n\nSecret.\n")
        try note("202408122320 Anti-travel guide.md", "# Anti-travel guide\n\nSecret.\n")
        store = try NoteStore(folder: notes)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func note(_ name: String, _ text: String) throws { try text.write(to: notes.appendingPathComponent(name), atomically: true, encoding: .utf8) }
    private func day(_ text: String) -> Date { ISO8601DateFormatter().date(from: text + "T20:00:00Z")! }
    @discardableResult
    private func publish(_ file: String, as kind: Site.Kind = .writing, keepsPrevious: Bool = true, on date: String = "2026-12-25") throws -> String {
        let proposal = try site.propose(file, from: store, now: day(date))
        try site.publish(proposal, as: kind, keepsPrevious: keepsPrevious, on: day(date)) {}
        return proposal.slug
    }
    private func files(_ slug: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: site.folder.path + "/notes/" + slug)) ?? []).sorted() }
    private func published(_ slug: String, _ file: String) -> String? { try? String(contentsOf: site.folder.appendingPathComponent("notes/\(slug)/\(file)"), encoding: .utf8) }

    // MARK: Whether the website has the latest text

    func testAnEditIsNotOnTheWebsiteUntilItIsPublished() throws {
        let file = try store.move(try store.create(title: "Walks").file, to: .essays)
        XCTAssertNil(site.isCurrent(file, from: store), "an empty note has nothing to publish")
        try store.update(file, text: "# Walks\n\nThey help.\n\n#place/essays")
        XCTAssertEqual(site.isCurrent(file, from: store), false)
        try publish(file)
        XCTAssertEqual(site.isCurrent(file, from: store), true)
        try store.update(file, text: "# Walks\n\nThey help.\n\n#place/essays #topic/self #pinned")
        XCTAssertEqual(site.isCurrent(file, from: store), true, "tags are not public")
        try store.update(file, text: "# Walks\n\nThey help me.\n\n#place/essays")
        XCTAssertEqual(site.isCurrent(file, from: store), false)
        try store.update(file, text: "# Long walks\n\nThey help.\n\n#place/essays")
        XCTAssertEqual(site.isCurrent(file, from: store), false, "the title is public")
        try store.update(file, text: "# Walks\n\nThey help.\n\n#place/lists")
        XCTAssertEqual(site.isCurrent(file, from: store), false, "it would move to Lists")
        try store.update(file, text: "# Walks\n\nThey help me.\n\n#place/essays #private")
        XCTAssertNil(site.isCurrent(file, from: store))
        try store.update(file, text: "# Walks\n\nThey help me.")
        XCTAssertNil(site.isCurrent(file, from: store), "journal notes are not published")
    }

    // MARK: What becomes public

    func testMetadataIsNeverPublished() {
        for text in ["---\nuid: [[202408111514]]\ntags: #a\n---\n\n# Title\n\nBody", "# Title\n\nBody\n\n---\nuid: [[202408111514]]\npublish: true\ntags: #a #b", "# Title\n\n---\nuid: [[202408111514]]\nsource: https://x.com\ntags:\n  - a\n---\n\nBody\n\n#inbox #pinned\n",
                     "# 202408111514 Title\r\n\r\nBody\r\n\r\n---\r\nuid: [[202408111514]]\r\ntags: \r\n"] {
            let clean = PublishedText.clean(text)
            XCTAssertEqual(clean.title, "Title", text)
            XCTAssertEqual(clean.text, "Body", text)
        }
    }

    func testOrdinaryTextUnderALineStays() {
        XCTAssertEqual(PublishedText.clean("One\n\n---\nNote: this stays\n\nTwo").text, "One\n\n---\nNote: this stays\n\nTwo")
        XCTAssertEqual(PublishedText.clean("One\n\n---\ntags: #a\n- An item").text, "One\n\n- An item")
        XCTAssertEqual(PublishedText.clean("```\n#tag\nuid: [[1]]\n```").text, "```\n#tag\nuid: [[1]]\n```")
    }

    func testOnlyTheTextShowingIsPublished() throws {
        let created = try store.create(title: "Draft").file
        var file = try store.update(created, text: "# Draft\n\nKept. Faded.")
        file = try store.perform(.ghost(part: .body, range: NSRange(location: 15, length: 6)), on: file, by: .me).file
        file = try store.perform(.addVersion(part: .body, range: NSRange(location: 9, length: 4), text: "Another"), on: file, by: .me).file
        file = try store.perform(.addToOverflow(text: "Aside"), on: file, by: .me).file
        XCTAssertEqual(try site.propose(file, from: store).text, "Kept.")
    }

    func testAPrivateNoteIsRefused() throws {
        let file = try store.update("202408122319 Anti-resume.md", text: "# Anti-resume\n\nSecret. #private")
        XCTAssertThrowsError(try site.propose(file, from: store)) { XCTAssertEqual($0 as? Site.Problem, .isPrivate) }
    }

    // MARK: Links

    func testLinksToUnpublishedNotesAreReported() throws {
        let proposal = try site.propose("202408111514 My anti-lists.md", from: store)
        XCTAssertEqual(proposal.unlinked, ["Anti-resume", "Anti-travel guide"])
        XCTAssertEqual(proposal.leftOut, ["Anti-projects"])
        XCTAssertEqual(proposal.text, "1. My Anti-projects [[202408111518]]\n2. My [[202408122319|Anti-resume]]\n3. [[202408122320|Anti-travel guide]]")
    }

    func testALinkIsNoLongerReportedOnceItsNoteIsPublished() throws {
        try publish("202408122319 Anti-resume.md")
        XCTAssertEqual(try site.propose("202408111514 My anti-lists.md", from: store).unlinked, ["Anti-travel guide"])
    }

    func testLinksToNotesThatDoNotExist() throws {
        let file = try store.create(title: "A").file
        try store.update(file, text: "# A\n\nSee [[Nowhere]] and [[209901010000]]. `[[ -f x ]]`")
        let proposal = try site.propose(file, from: store)
        XCTAssertEqual(proposal.text, "See Nowhere and [[209901010000]]. `[[ -f x ]]`")
        XCTAssertEqual([proposal.unlinked, proposal.leftOut], [["Nowhere"], ["209901010000"]])
    }

    // MARK: Copies

    func testEditsStayPrivateUntilPublishedAgain() throws {
        let slug = try publish("202408111518 Anti-projects.md")
        try store.update("202408111518 Anti-projects.md", text: "# Anti-projects\n\nChanged.")
        XCTAssertEqual(published(slug, "2026-12-25.md"), "A writing tool.\n")
        try publish("202408111518 Anti-projects.md", on: "2026-12-30")
        XCTAssertEqual(files(slug), ["2026-12-25.md", "note.json"])
        XCTAssertEqual(published(slug, "2026-12-25.md"), "Changed.\n")
        XCTAssertEqual(site.records()[slug]?.started, "2024-08-11")
    }

    func testARenamedNoteKeepsItsAddress() throws {
        let slug = try publish("202408111518 Anti-projects.md")
        let plain = try store.create(title: "No ID").file
        try store.update(plain, text: "# No ID\n\nText")
        let other = try publish(plain)
        let renamed = try XCTUnwrap(store.rename("202408111518 Anti-projects.md", to: "Unbuilt")), moved = try XCTUnwrap(store.rename(plain, to: "Still no ID"))
        XCTAssertEqual(try publish(renamed), slug)
        XCTAssertEqual(try publish(moved), other)
        XCTAssertEqual(site.records()[slug]?.title, "Unbuilt")
    }

    func testTwoNotesWithOneIDAreNotMixedUp() throws {
        try note("202408111518 Twin.md", "# Twin\n\nOther text.")
        store.reload()
        XCTAssertEqual(try publish("202408111518 Anti-projects.md"), "anti-projects")
        XCTAssertEqual(try publish("202408111518 Twin.md"), "twin")
        XCTAssertEqual(published("anti-projects", "2026-12-25.md"), "A writing tool.\n")
    }

    func testTheWebsitesOwnPagesAreNotOverwritten() throws {
        for (title, slug) in [("Writing", "writing-2"), ("Lists", "lists-2"), ("Café’s “best”", "cafes-best")] {
            let file = try store.create(title: title).file
            try store.update(file, text: "# \(title)\n\nText")
            XCTAssertEqual(try publish(file), slug)
        }
    }

    func testTheNotesPlaceDecidesItsPage() throws {
        func kind(_ title: String, in place: Place) throws -> Site.Kind? {
            let file = try store.create(title: title).file
            return Site.Kind(of: store.note(try store.move(file, to: place))!)
        }
        XCTAssertEqual(try kind("On walks", in: .essays), .writing)
        XCTAssertEqual(try kind("Albums", in: .lists), .list)
        XCTAssertNil(try kind("A thought", in: .ideas))
        XCTAssertNil(try kind("Tuesday", in: .journal))
        XCTAssertEqual(try kind("Home", in: .journal), .home)
        XCTAssertNil(try kind("Home cooking", in: .journal))
    }

    func testAPreviewLeavesTheWebsiteAlone() throws {
        let slug = try publish("202408111518 Anti-projects.md")
        for folder in [".git", "dist"] { try FileManager.default.createDirectory(at: site.folder.appendingPathComponent(folder), withIntermediateDirectories: true) }
        try "build".write(to: site.folder.appendingPathComponent("build.py"), atomically: true, encoding: .utf8)
        try store.update("202408111518 Anti-projects.md", text: "# Anti-projects\n\nChanged.")
        let copy = root.appendingPathComponent("preview")
        try site.preview(try site.propose("202408111518 Anti-projects.md", from: store), as: .writing, keepsPrevious: false, in: copy)
        XCTAssertEqual(published(slug, "2026-12-25.md"), "A writing tool.\n")
        XCTAssertEqual(try String(contentsOf: copy.appendingPathComponent("notes/\(slug)/2026-12-25.md"), encoding: .utf8), "Changed.\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: copy.path).sorted(), ["build.py", "notes"])
    }

    func testOnlyOneHomePage() throws {
        try publish("202408111518 Anti-projects.md", as: .home)
        XCTAssertThrowsError(try publish("202408122319 Anti-resume.md", as: .home)) { XCTAssertEqual($0 as? Site.Problem, .homeExists("Anti-projects")) }
        XCTAssertNoThrow(try publish("202408111518 Anti-projects.md", as: .home))
    }

    func testAFailureLeavesWhatWasPublished() throws {
        struct Failed: Error {}
        let slug = try publish("202408111518 Anti-projects.md")
        try store.update("202408111518 Anti-projects.md", text: "# Anti-projects\n\nChanged.")
        let proposal = try site.propose("202408111518 Anti-projects.md", from: store)
        XCTAssertThrowsError(try site.publish(proposal, as: .writing, keepsPrevious: false) { throw Failed() })
        XCTAssertThrowsError(try site.unpublish(slug) { throw Failed() })
        XCTAssertEqual(published(slug, "2026-12-25.md"), "A writing tool.\n")
        let new = try site.propose("202408122319 Anti-resume.md", from: store)
        XCTAssertThrowsError(try site.publish(new, as: .writing, keepsPrevious: false) { throw Failed() })
        XCTAssertEqual(files(new.slug), [])
    }

    func testUnpublishRemovesEveryVersion() throws {
        let slug = try publish("202408111518 Anti-projects.md")
        try site.unpublish(slug) {}
        XCTAssertEqual(files(slug), [])
        XCTAssertNil(site.published(store.note("202408111518 Anti-projects.md")!, in: store))
    }

    // MARK: List versions

    func testAListKeepsAVersionForEachDayItIsPublished() throws {
        let file = try store.create(title: "Albums").file
        func publish(_ items: [String], on date: String, keepsPrevious: Bool = true) throws {
            try store.update(file, text: "# Albums\n\n" + items.map { "- [\($0)](https://x.com)" }.joined(separator: "\n"))
            try self.publish(file, as: .list, keepsPrevious: keepsPrevious, on: date)
        }
        try publish(["Blonde", "Sour"], on: "2026-12-25")
        try publish(["Blonde", "Currents"], on: "2027-01-10")
        try publish(["Blonde", "Currents", "Awake"], on: "2027-01-10")
        XCTAssertEqual(files("albums"), ["2026-12-25.md", "2027-01-10.md", "note.json"])
        try publish(["Blonde", "Currents", "Awake!"], on: "2027-02-01", keepsPrevious: false)
        XCTAssertEqual(files("albums"), ["2026-12-25.md", "2027-01-10.md", "note.json"])
        XCTAssertEqual(PublishedText.items(published("albums", "2027-01-10.md")!), ["Blonde", "Currents", "Awake!"])
    }

    func testWhatChangedInAList() throws {
        let file = try store.create(title: "Albums").file
        try store.update(file, text: "# Albums\n\n1. Blonde\n2. Sour\n3. Awake")
        XCTAssertTrue(try site.propose(file, from: store).looksLikeList)
        try publish(file, as: .list)
        try store.update(file, text: "# Albums\n\n1. Awake\n2. Blonde\n3. Currents")
        let proposal = try site.propose(file, from: store)
        XCTAssertEqual([proposal.added, proposal.removed], [1, 1])
        XCTAssertEqual(proposal.published, .list)
    }

    // MARK: Pictures

    func testPicturesAreCopiedWithoutTheirLocation() throws {
        let media = notes.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let picture = media.appendingPathComponent("half dome.jpg")
        let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let out = CGImageDestinationCreateWithURL(picture as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(out, context.makeImage()!, [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 37.7, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 119.5, kCGImagePropertyGPSLongitudeRef: "W"]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(out))
        func gps(_ url: URL) -> Any? { CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }?[kCGImagePropertyGPSDictionary] }
        XCTAssertNotNil(gps(picture))

        let file = try store.create(title: "Hike").file
        try store.update(file, text: "# Hike\n\n![me](media/half%20dome.jpg)\n\n![](media/gone.jpg) ![](../../secret.png) ![](https://x.com/a.png)")
        let proposal = try site.propose(file, from: store)
        XCTAssertEqual(proposal.missingPictures, ["media/gone.jpg", "../../secret.png"])
        XCTAssertTrue(proposal.text.hasPrefix("![me](<media/half-dome.jpg>)"))
        XCTAssertTrue(proposal.text.hasSuffix("![](https://x.com/a.png)"))
        try publish(file)
        let copy = site.folder.appendingPathComponent("notes/hike/media/half-dome.jpg")
        XCTAssertNotNil(CGImageSourceCreateWithURL(copy as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertNil(gps(copy))
        try store.update(file, text: "# Hike\n\nNo pictures now.")
        try publish(file)
        XCTAssertEqual(files("hike"), ["2026-12-25.md", "note.json"])
    }
}
