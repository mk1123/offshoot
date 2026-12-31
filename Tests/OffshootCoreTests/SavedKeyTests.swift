import XCTest
@testable import OffshootCore

final class SavedKeyTests: XCTestCase {
    func testAKeyIsKeptReplacedAndRemoved() {
        let key = SavedKey(service: "offshoot-test-\(UUID().uuidString)")
        defer { key.save("") }
        XCTAssertNil(key.value)
        XCTAssertTrue(key.save(" first\n"))
        XCTAssertEqual(key.value, "first")
        XCTAssertTrue(key.save("second"))
        XCTAssertEqual(key.value, "second")
        XCTAssertTrue(key.save(""))
        XCTAssertNil(key.value)
    }
}
