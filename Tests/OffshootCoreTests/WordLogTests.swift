import XCTest
@testable import OffshootCore

final class WordLogTests: XCTestCase {
    /// Types a text one key at a time at the end of another.
    private func typed(_ keys: String, after start: String = "") -> Int {
        var text = start, words = 0
        for key in keys { words += WordLog.added(replacing: NSRange(location: (text as NSString).length, length: 0), in: text, with: String(key)); text.append(key) }
        return words
    }

    func testEachWordTypedCountsOnce() {
        XCTAssertEqual(typed("I don’t mind the rain.\n- 2 cafés"), 7)
        XCTAssertEqual(typed("ing", after: "walk"), 0, "going on with a word")
    }

    func testCorrectingAndDeletingAddNothing() {
        XCTAssertEqual(WordLog.added(replacing: NSRange(location: 0, length: 3), in: "teh rain", with: "the"), 0)
        XCTAssertEqual(WordLog.added(replacing: NSRange(location: 0, length: 4), in: "the rain", with: ""), 0)
        XCTAssertEqual(WordLog.added(replacing: NSRange(location: 4, length: 0), in: "the rain", with: "[[Quiet cafés]]"), 0)
    }

    func testDictatedWordsCount() { XCTAssertEqual(WordLog.added(replacing: NSRange(location: 3, length: 0), in: "the", with: " rain in spring"), 3) }

    func testDaysAddUpOverDevicesAndSaves() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("offshoot-words-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let day = Date(timeIntervalSince1970: 1_798_830_000), mac = WordLog(folder: folder, device: "Mac", isShared: false), phone = WordLog(folder: folder, device: "iPhone", isShared: false)
        mac.add(3, on: day); mac.save(); mac.add(4, on: day); mac.save(); phone.add(5, on: day); phone.save(); phone.add(1, on: day + 86_400)
        _ = mac.total()
        XCTAssertEqual(phone.total(), [WordLog.day(day): 12, WordLog.day(day + 86_400): 1])
    }

    func testAWeekStartsOnMonday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let friday = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12))!, sunday = calendar.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 23))!
        for date in [friday, sunday] {
            let week = WordLog.week(of: date, in: ["2026-12-27": 9, "2026-12-28": 1, "2027-01-01": 5, "2027-01-03": 7, "2027-01-04": 9], calendar: calendar)
            XCTAssertEqual(week.map(\.words), [1, 0, 0, 0, 5, 0, 7])
        }
    }
}
