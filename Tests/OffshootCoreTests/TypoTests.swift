import XCTest
@testable import OffshootCore

final class TypoTests: XCTestCase {
    func testCommonTyposAreCorrected() {
        for (typed, word) in ["teh": "the", "adn": "and", "recieve": "receive", "becuase": "because", "thier": "their", "definately": "definitely", "seperate": "separate", "wierd": "weird", "dont": "don't",
                              "alot": "a lot", "freind": "friend", "tommorow": "tomorrow", "beleive": "believe", "untill": "until", "whcih": "which", "taht": "that", "jsut": "just", "wiht": "with", "hte": "the",
                              "occured": "occurred", "Teh": "The", "thats": "that's"] {
            XCTAssertTrue(Typo.isClear(typed, for: word), typed)
        }
    }

    /// Words from his notes for which the Mac's checker proposes something else.
    func testNamesAndNewWordsStay() {
        for (typed, word) in ["herdr": "herd", "worktree": "corktree", "zettel": "settle", "qualia": "quail", "readwise": "readies", "cloze": "close", "meeples": "maples", "bufferbloat": "buffer bloat", "notetaking": "note taking",
                              "olf": "old", "uid": "did", "atua": "aqua", "jsomers": "isomers", "wikilinks": "wikilcnks", "nontechnological": "non technological", "TikToks": "TikTok's", "DJing": "Doing", "Nin": "Non"] {
            XCTAssertFalse(Typo.isClear(typed, for: word), typed)
        }
    }

    private func word(_ text: String) -> String? { Typo.word(endingAt: (text as NSString).length, in: text).map { (text as NSString).substring(with: $0) } }

    func testWhereWordsAreCorrected() {
        for text in ["we saw teh", "teh", "- teh", "> \"teh", "one\nteh", "*teh", "**teh", "_teh", "(teh", "`code` teh", "[[Note]] teh"] { XCTAssertEqual(word(text), "teh", text) }
        for text in ["`teh", "[[teh", "[[a teh", "#teh", "a/teh", "https://teh", "x.teh", "a_teh", "7teh", "---\nteh"] { XCTAssertNil(text == "---\nteh" ? word(text + "\n---\n") : word(text), text) }
        XCTAssertEqual(word("We left. Teh"), "Teh")
        XCTAssertEqual(word("# Teh"), "Teh")
        XCTAssertNil(word("I met Gavriel"), "a capital inside a sentence is a name")
    }
}
