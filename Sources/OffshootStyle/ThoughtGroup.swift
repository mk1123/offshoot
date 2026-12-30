#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import OffshootCore

extension NSAttributedString.Key {
    /// The thoughts from other notes that a sentence brings together, drawn below it.
    package static let group = NSAttributedString.Key("offshoot.group")
}

/// Thoughts from other notes under a sentence. They are drawn, and are no part of the note's text.
package final class ThoughtGroup: NSObject {
    package let items: [(text: NSAttributedString, support: Support)]
    private let line: CGFloat
    private static let most: CGFloat = 3 // lines of each

    package init(_ thoughts: [(words: String, note: String, support: Support)], size: CGFloat) {
        line = round(size * Theme.lineHeight)
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = line
        style.maximumLineHeight = line
        style.headIndent = ("- " as NSString).size(withAttributes: [.font: Theme.font(size)]).width
        items = thoughts.map { words, note, support in
            let text = NSMutableAttributedString(string: "- ", attributes: [.font: Theme.font(size), .foregroundColor: Theme.marker])
            text.append(NSAttributedString(string: words + "  ", attributes: [.font: Theme.font(size), .foregroundColor: Theme.secondary]))
            text.append(NSAttributedString(string: note, attributes: [.font: Theme.font(size), .foregroundColor: Theme.accent]))
            text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
            return (text, support)
        }
    }

    package func heights(_ width: CGFloat) -> [CGFloat] {
        items.map { min(ceil($0.text.boundingRect(with: CGSize(width: width, height: 10_000), options: .usesLineFragmentOrigin, context: nil).height), Self.most * line) }
    }

    override package func isEqual(_ other: Any?) -> Bool {
        guard let other = other as? ThoughtGroup, other.line == line, other.items.count == items.count else { return false }
        return zip(items, other.items).allSatisfy { $0.text.isEqual(to: $1.text) && $0.support == $1.support }
    }
    override package var hash: Int { items.count }
}
