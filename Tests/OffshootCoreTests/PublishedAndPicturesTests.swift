import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import OffshootCore

final class PublishedAndPicturesTests: XCTestCase {
    private var root: URL!
    private var store: NoteStore!
    private var site: Site!
    private var notes: URL { root.appendingPathComponent("notes") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-pictures-test-\(UUID().uuidString)")
        site = Site(folder: root.appendingPathComponent("site"))
        for folder in [notes, root.appendingPathComponent("site/notes")] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        for (name, text) in ["202308202308 Albums": "# Albums\n\nBlonde #lists", "202309021540 Honks": "# Honks\n\nI'm drifting #lists\n\n---\npublish: true", "Essay": "# Essay\n\nWords"] {
            try text.write(to: notes.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8)
        }
        store = try NoteStore(folder: notes)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func publish(_ file: String) throws { try site.publish(try site.propose(file, from: store), as: .writing, keepsPrevious: true) {} }

    // MARK: Published notes

    func testPublishedSearchFindsWhatIsOnTheWebsite() throws {
        XCTAssertEqual(site.published(in: store), [])
        try publish("202308202308 Albums.md"); try publish("Essay.md")
        store.published = site.published(in: store)
        func found(_ query: String) -> Set<String> { Set(store.find(query, order: .created).map(\.title)) }
        XCTAssertEqual(found("is:published"), ["Albums", "Essay"], "the old website's marker does not count")
        XCTAssertEqual(found("is:published #lists"), ["Albums"])
        XCTAssertEqual(found("IS:Published "), ["Albums", "Essay"])
        XCTAssertEqual(found("is:pub"), [])
    }

    func testThePublishedSearchIsNeverATitleOrASubject() {
        for query in ["is:published", "is:published blonde"] {
            XCTAssertFalse(Search.couldBeTitle(query))
            XCTAssertFalse(Related.applies(to: query))
            XCTAssertNil(WebPage.address(in: query))
        }
    }

    // MARK: Pictures

    private func picture(_ type: UTType, width: Int = 4, orientation: Int = 1) -> Data {
        let context = CGContext(data: nil, width: width, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let data = NSMutableData(), destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyOrientation: orientation, kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
    private func file(_ name: String, _ data: Data) throws -> URL {
        let place = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try data.write(to: place.appendingPathComponent(name))
        return place.appendingPathComponent(name)
    }
    private func about(_ path: String) -> [CFString: Any] {
        let source = CGImageSourceCreateWithURL(notes.appendingPathComponent(path) as CFURL, nil)!
        var about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
        about["type" as CFString] = CGImageSourceGetType(source)
        return about
    }

    func testAPictureFileIsCopiedUnderANameThatLinksCanHold() throws {
        let data = picture(.png)
        XCTAssertEqual(try store.addPicture(at: file("Screenshot 2026-12-26 (1) at 9.41.png", data)), "media/Screenshot-2026-12-26-1-at-9.41.png")
        XCTAssertEqual(try Data(contentsOf: notes.appendingPathComponent("media/Screenshot-2026-12-26-1-at-9.41.png")), data)
        XCTAssertEqual(try store.addPicture(at: file("Café.PNG", data)), "media/Cafe.png")
        XCTAssertEqual(try store.addPicture(at: file("[].png", data)), "media/picture.png")
    }

    func testAnotherPictureWithTheSameNameNeverReplacesTheFirst() throws {
        let first = picture(.png), second = picture(.png, width: 8)
        XCTAssertEqual(try store.addPicture(at: file("cat.png", first)), "media/cat.png")
        XCTAssertEqual(try store.addPicture(at: file("cat.png", second)), "media/cat-2.png")
        XCTAssertEqual(try store.addPicture(at: file("cat.png", first)), "media/cat.png", "the same picture is kept once")
        XCTAssertEqual(try Data(contentsOf: notes.appendingPathComponent("media/cat.png")), first)
    }

    func testAPictureAlreadyInTheFolderIsOnlyLinked() throws {
        _ = try store.addPicture(at: file("cat.png", picture(.png)))
        try picture(.png, width: 6).write(to: notes.appendingPathComponent("media/two (cats).png"))
        XCTAssertEqual(try store.addPicture(at: notes.appendingPathComponent("media/two (cats).png")), "media/two%20%28cats%29.png")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: notes.path + "/media").count, 2)
    }

    func testKindsTheWebsiteCannotShowAreConverted() throws {
        let photo = try store.addPicture(at: file("IMG_1.HEIC", picture(.heic, orientation: 6)))
        XCTAssertEqual(photo, "media/IMG_1.jpg")
        XCTAssertEqual(about(photo)["type" as CFString] as? String, "public.jpeg")
        XCTAssertEqual(about(photo)[kCGImagePropertyOrientation] as? Int, 6, "a turned photo stays the right way up")
        let pasted = try store.addPicture(picture(.tiff))
        XCTAssertNotNil(pasted.range(of: #"^media/pasted-\d{8}-\d{6}\.png$"#, options: .regularExpression), pasted)
        XCTAssertEqual((about(pasted)[kCGImagePropertyDPIWidth] as? Double ?? 0).rounded(), 144, "a screenshot keeps its size")
    }

    func testWhatIsNotAPictureIsRefused() throws {
        XCTAssertThrowsError(try store.addPicture(at: file("notes.png", Data("words".utf8))))
        XCTAssertThrowsError(try store.addPicture(Data()))
        XCTAssertFalse(FileManager.default.fileExists(atPath: notes.path + "/media"))
    }

    func testAnAddedPictureIsPublished() throws {
        let path = try store.addPicture(at: file("My cat.png", picture(.png)))
        try store.update("Essay.md", text: "# Essay\n\nWords\n\n![](\(path))")
        let proposal = try site.propose("Essay.md", from: store)
        XCTAssertEqual(proposal.missingPictures, [])
        try publish("Essay.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: site.folder.path + "/notes/essay/media/My-cat.png"))
    }
}
