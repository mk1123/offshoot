import XCTest
@testable import OffshootCore

/// The text system may report an edit together with unchanged text beside it, such as the line break after a list item.
final class WidenedEditTests: XCTestCase {
    private let old = "x\n- One\n- Two\ny" as NSString
    private var passage: Span { Span(range: NSRange(location: 2, length: 11), kind: .variants(Variants(author: .me))) }

    func testUnchangedTextAroundAPassageIsNoPartOfTheEdit() {
        for (range, new) in [(NSRange(location: 2, length: 12), "S\n"), (NSRange(location: 1, length: 12), "\nS"), (NSRange(location: 1, length: 13), "\nS\n")] {
            for joining in [nil, passage.range] {
                let moved = Content.moved([passage], replacing: range, in: old, with: new as NSString, joining: joining)
                XCTAssertEqual(moved.map(\.range), [NSRange(location: 2, length: 1)], "\(range) \(new.debugDescription)")
            }
        }
    }

    func testDeletingMoreThanThePassageStillRemovesIt() {
        XCTAssertEqual(Content.moved([passage], replacing: NSRange(location: 2, length: 12), in: old, with: "").count, 0)
        XCTAssertEqual(Content.moved([passage], replacing: NSRange(location: 1, length: 13), in: old, with: "S").count, 0)
    }
}
