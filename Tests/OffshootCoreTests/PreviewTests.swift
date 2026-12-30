import XCTest
@testable import OffshootCore

/// The second line of a note in the list says something the title does not.
final class PreviewTests: XCTestCase {
    private func preview(_ title: String, _ text: String) throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try text.write(to: folder.appendingPathComponent(title + ".md"), atomically: true, encoding: .utf8)
        let store = try NoteStore(folder: folder)
        return try XCTUnwrap(store.note(title + ".md")).preview
    }

    func testATitleWithOtherCapitalsIsNotRepeated() throws {
        XCTAssertEqual(try preview("Things I never regret", "# Things I Never Regret\n\nGoing for a run.\n"), "Going for a run.")
    }

    func testATitleAfterAnOldIDIsNotRepeated() throws {
        XCTAssertEqual(try preview("Traffic in town", "# 202309021543 Traffic in town\n\nHonking is polite.\n"), "Honking is polite.")
    }

    func testAnOldIDIsLeftOutOfAnotherHeading() throws {
        XCTAssertEqual(try preview("Sleep", "# 202307230757 Differences between nights\n"), "Differences between nights")
    }

    func testOtherFirstLinesStay() throws {
        XCTAssertEqual(try preview("Notes on \"Deep Work\"", "# Deep Work\n\nFocus.\n"), "Deep Work")
        XCTAssertEqual(try preview("Counting", "202309021543\n"), "202309021543")
    }
}
