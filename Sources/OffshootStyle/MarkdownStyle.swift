#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import OffshootCore

extension NSAttributedString.Key {
    /// The linked note's title, drawn after a link that only shows an ID.
    package static let linkTitle = NSAttributedString.Key("offshoot.linkTitle")
    /// The path of a picture, drawn below the line that links to it.
    package static let picture = NSAttributedString.Key("offshoot.picture")
}

/// Styles Markdown as it is typed. The text itself is never changed.
package final class MarkdownStyle: NSObject, NSTextStorageDelegate {
    package var size: CGFloat = Theme.defaultTextSize
    package var maxTitleWidth: CGFloat = 400
    /// The width of a line of text, which pictures fit in.
    package var columnWidth: CGFloat = 600
    package var images: NoteImages?
    /// The passage a new version is being written in, which takes in what is typed at its ends.
    package var joining: NSRange?
    /// Among the points: the numbers of those something was written from, which are crossed out. Nil in any other text.
    package var used: Set<Int>?
    /// The points a paragraph is being written from, shown above it.
    package struct Prompt {
        package let place: Int, text: NSAttributedString
        /// Between two points.
        private static let gap: CGFloat = 6
        package init(_ points: [String], above place: Int, size: CGFloat) {
            self.place = place
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = round(size * Theme.lineHeight)
            style.maximumLineHeight = style.minimumLineHeight
            style.paragraphSpacing = Self.gap
            text = NSAttributedString(string: points.joined(separator: "\n"), attributes: [.font: Theme.font(size), .foregroundColor: Theme.secondary, .paragraphStyle: style])
        }
        package func height(_ width: CGFloat) -> CGFloat { ceil(text.boundingRect(with: CGSize(width: width, height: 10_000), options: .usesLineFragmentOrigin, context: nil).height) }
    }
    package static let promptGap: CGFloat = 8
    package var prompt: Prompt?
    /// How far in each thought is, by its name, and what is drawn under it.
    package var depths: [String: Int] = [:]
    package var groups: [String: ThoughtGroup] = [:]
    /// Whether faded text is left out.
    package var hidesGhosts = false
    package static let step: CGFloat = 26, groupGap: CGFloat = 4
    /// The title of the note a link points at, or nil when there is none.
    package var titleOfLink: ((String) -> String?)?
    /// The passages in the text, kept in step with every edit.
    package private(set) var spans: [Span] = []
    /// Edits made since the note was last told about them.
    package var edits: [(range: NSRange, text: String)] = []
    private var before: NSString = ""
    /// The text edited since it was last styled, and how much longer it got.
    private var unstyled: NSRange?
    private var grown = 0
    private var frontEnd = 0

    private static func pattern(_ text: String, lines: Bool = true) -> NSRegularExpression {
        try! NSRegularExpression(pattern: text, options: lines ? .anchorsMatchLines : [])
    }
    private static let heading = pattern(#"^(#{1,6}) .*$"#)
    private static let quote = pattern(#"^>.*$"#)
    private static let list = pattern(#"^([ \t]*(?:[-*+]|\d+\.) +(?:\[[ xX]\] +)?)"#)
    private static let strike = pattern(#"(~~)(?=[^\s~])(.*?[^\s~])(~~)(?!~)"#)
    private static let code = pattern(#"`[^`\n]+`"#)
    private static let tag = pattern(#"(?<![\w#&/\[(])#[\w][\w/-]*"#)
    private static let namedLink = pattern(#"\[([^\]\n]+)\]\((https?://[^\s)]+)\)"#)
    private static let web = pattern(#"https?://[^\s)>\]]+"#)

    private static let picture = pattern(#"!\[[^\]\n]*\]\(([^)\n]+)\)"#)

    /// The tag at a place in the text, with its `#`.
    package static func tag(at index: Int, in text: String) -> String? {
        let ns = text as NSString
        guard index < ns.length else { return nil }
        let line = ns.lineRange(for: NSRange(location: index, length: 0))
        return tag.matches(in: text, range: line).first { NSLocationInRange(index, $0.range) }.map { ns.substring(with: $0.range) }
    }

    /// Every `[name](address)` link in the text.
    package static func namedLinks(in text: String) -> [NSRange] { namedLink.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range) }

    /// The address of the `[name](address)` link at a place in the text.
    package static func namedLink(at index: Int, in text: String) -> URL? {
        let ns = text as NSString
        let line = ns.lineRange(for: NSRange(location: index, length: 0))
        return namedLink.matches(in: text, range: line).first { NSLocationInRange(index, $0.range) }.flatMap { URL(string: ns.substring(with: $0.range(at: 2))) }
    }

    /// The website at a place in the text: that of a `[name](address)` link, or an address on its own.
    package static func website(at index: Int, in text: String) -> URL? {
        if let url = namedLink(at: index, in: text) { return url }
        let ns = text as NSString
        guard index < ns.length else { return nil }
        return web.matches(in: text, range: ns.lineRange(for: NSRange(location: index, length: 0))).first { NSLocationInRange(index, $0.range) }
            .flatMap { URL(string: ns.substring(with: $0.range).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?\"'”’"))) }
    }

    package var body: [NSAttributedString.Key: Any] {
        [.font: Theme.font(size), .foregroundColor: Theme.text, .paragraphStyle: paragraph(), .baselineOffset: lift(of: Theme.font(size), in: lineHeight)]
    }

    private var lineHeight: CGFloat { round(size * Theme.lineHeight) }

    /// Every line has the same height, so the caret does too.
    private func paragraph() -> NSMutableParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = paragraph.minimumLineHeight
        return paragraph
    }

    /// Centres letters in their line. Without it they stand at the bottom.
    private func lift(of font: PlatformFont, in height: CGFloat) -> CGFloat {
        max(0, round((height - (font.ascender - font.descender + font.leading)) / 2))
    }

    /// Only notes what changed. Styling here would widen the edit to its whole paragraph, and the caret would jump to the paragraph's end.
    package func textStorage(_ storage: NSTextStorage, didProcessEditing mask: TextEditActions, range: NSRange, changeInLength delta: Int) {
        guard mask.contains(.editedCharacters) else { return }
        let new = (storage.string as NSString).substring(with: range)
        let old = NSRange(location: range.location, length: range.length - delta)
        edits.append((old, new))
        if !spans.isEmpty { setSpans(Content.moved(spans, replacing: old, in: before, with: new as NSString, joining: joining), in: storage.string) }
        if let earlier = unstyled {
            let start = min(earlier.location, range.location)
            let end = NSMaxRange(earlier) >= NSMaxRange(old) ? NSMaxRange(earlier) + delta : NSMaxRange(earlier)
            unstyled = NSRange(location: start, length: max(end, NSMaxRange(range)) - start)
        } else { unstyled = range }
        grown += max(delta, 0)
    }

    /// Styles the paragraphs that were edited.
    package func styleEdits(in storage: NSTextStorage) {
        guard var range = unstyled else { return }
        let front = Markdown.frontMatter(of: storage.string).map(NSMaxRange) ?? 0
        if range.location <= max(front, frontEnd) {
            range = NSRange(location: 0, length: max(front, frontEnd + grown, NSMaxRange(range)))
        }
        frontEnd = front
        // The space below a paragraph depends on the next one, so the paragraph above is styled too.
        // One more character at the end: a new line break also changes the paragraph after it.
        let first = (storage.string as NSString).paragraphRange(for: NSRange(location: min(range.location, storage.length), length: 0)).location
        let start = max(0, first - 1)
        let edited = (storage.string as NSString).paragraphRange(for: NSRange(location: start, length: min(storage.length, NSMaxRange(range) + 1) - start))
        // Styling text that has not been laid out since it was typed makes the text system lay out everything below it again, instead of moving it.
        storage.layoutManagers.forEach { $0.ensureLayout(forCharacterRange: edited) }
        apply(to: storage, around: edited)
    }

    package func setSpans(_ spans: [Span], in text: String) {
        self.spans = spans
        // A text storage's string can be the storage itself and change with it, so this has to be a copy.
        before = spans.isEmpty ? "" : NSString(string: text).copy() as! NSString
    }

    package func apply(to storage: NSTextStorage, around range: NSRange) {
        (unstyled, grown) = (nil, 0)
        guard storage.length > 0 else { return }
        let range = (storage.string as NSString).paragraphRange(for: range)
        let wanted = Styled(storage, range)
        style(wanted)
        // Setting a style lays the text out again even when nothing changes, so typing in a long paragraph would cost more with each line of it.
        let changes = wanted.differences(from: storage)
        guard !changes.isEmpty else { return }
        storage.beginEditing()
        for (range, attributes) in changes { storage.setAttributes(attributes, range: range) }
        storage.endEditing()
    }

    /// The style some paragraphs should have, worked out beside the text. Its ranges are those of the whole text.
    private final class Styled {
        let string: String, range: NSRange
        private let text: NSMutableAttributedString

        init(_ storage: NSTextStorage, _ range: NSRange) {
            (string, self.range) = (storage.string, range)
            text = NSMutableAttributedString(string: (storage.string as NSString).substring(with: range))
        }

        private func own(_ range: NSRange) -> NSRange { NSRange(location: range.location - self.range.location, length: range.length) }
        func setAttributes(_ attributes: [NSAttributedString.Key: Any], range: NSRange) { text.setAttributes(attributes, range: own(range)) }
        func addAttributes(_ attributes: [NSAttributedString.Key: Any], range: NSRange) { text.addAttributes(attributes, range: own(range)) }
        func addAttribute(_ key: NSAttributedString.Key, value: Any, range: NSRange) { text.addAttribute(key, value: value, range: own(range)) }
        func attribute(_ key: NSAttributedString.Key, at index: Int) -> Any? { text.attribute(key, at: index - range.location, effectiveRange: nil) }
        func enumerateAttribute(_ key: NSAttributedString.Key, in range: NSRange, _ work: (Any?, NSRange) -> Void) {
            text.enumerateAttribute(key, in: own(range)) { value, part, _ in work(value, NSRange(location: part.location + self.range.location, length: part.length)) }
        }

        /// The parts of the text that have another style than this.
        func differences(from storage: NSTextStorage) -> [(NSRange, [NSAttributedString.Key: Any])] {
            var found: [(NSRange, [NSAttributedString.Key: Any])] = [], index = 0
            while index < range.length {
                var new = NSRange(), old = NSRange()
                let wanted = text.attributes(at: index, effectiveRange: &new)
                var present = storage.attributes(at: index + range.location, effectiveRange: &old)
                // The text system puts another font on characters that this one lacks, such as emoji, and keeps the one that was asked for.
                if let asked = present.removeValue(forKey: Self.askedFont) { present[.font] = asked }
                let end = min(NSMaxRange(new), NSMaxRange(old) - range.location)
                if !(wanted as NSDictionary).isEqual(to: present) { found.append((NSRange(location: index + range.location, length: end - index), wanted)) }
                index = end
            }
            return found
        }
        private static let askedFont = NSAttributedString.Key("NSOriginalFont")
    }

    package func applyAll(to storage: NSTextStorage) {
        frontEnd = Markdown.frontMatter(of: storage.string).map(NSMaxRange) ?? 0
        apply(to: storage, around: NSRange(location: 0, length: storage.length))
    }

    private func style(_ storage: Styled) {
        let string = storage.string, range = storage.range
        let ns = string as NSString
        storage.setAttributes(body, range: range)
        func each(_ pattern: NSRegularExpression, _ style: (NSTextCheckingResult) -> Void) {
            pattern.enumerateMatches(in: string, range: range) { match, _, _ in if let match { style(match) } }
        }
        func color(_ color: PlatformColor, _ range: NSRange) { storage.addAttribute(.foregroundColor, value: color, range: range) }

        /// The Mac's pointer changes over links.
        func pointer(_ range: NSRange) {
            #if canImport(AppKit)
            storage.addAttribute(.cursor, value: NSCursor.pointingHand, range: range)
            #endif
        }

        each(Self.quote) { color(Theme.secondary, $0.range) }
        each(Self.list) { match in
            let hanging = self.paragraph()
            hanging.headIndent = (ns.substring(with: match.range) as NSString).size(withAttributes: [.font: Theme.font(self.size)]).width
            storage.addAttribute(.paragraphStyle, value: hanging, range: ns.paragraphRange(for: match.range))
            color(Theme.marker, match.range)
        }
        each(Self.heading) { match in
            storage.addAttribute(.font, value: Theme.font(self.size, .semibold), range: match.range)
        }
        let emphasis = Emphasis.all(in: string, range: range)
        for match in emphasis.bold {
            storage.addAttribute(.font, value: Theme.font(size, .semibold), range: match.words)
            color(Theme.faint, match.open); color(Theme.faint, match.close)
        }
        for match in emphasis.italic {
            // Bold words in italic ones stay bold.
            storage.enumerateAttribute(.font, in: match.words) { font, part in
                let isBold = (font as? PlatformFont)?.fontName.contains("Bold") == true
                storage.addAttribute(.font, value: Theme.font(self.size, isBold ? .semibold : .regular, italic: true), range: part)
            }
            color(Theme.faint, match.open); color(Theme.faint, match.close)
        }
        each(Self.strike) { match in
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: match.range(at: 2))
            color(Theme.faint, match.range(at: 1)); color(Theme.faint, match.range(at: 3))
        }
        each(Self.code) { color(Theme.secondary, $0.range) }
        each(Self.tag) { color(Theme.secondary, $0.range); pointer($0.range) }
        each(Self.web) { match in
            color(Theme.accent, match.range)
            pointer(match.range)
        }
        each(Self.namedLink) { match in
            color(Theme.faint, match.range)
            color(Theme.accent, match.range(at: 1))
            pointer(match.range)
        }
        if frontEnd > range.location {
            let front = NSIntersectionRange(range, NSRange(location: 0, length: frontEnd))
            storage.setAttributes(body, range: front)
            color(Theme.faint, front)
        }
        each(Self.picture) { self.makeRoom(for: $0, in: storage) }
        if let prompt, prompt.place > 0, prompt.place <= ns.length {
            // Like a picture, it stands in space left below the line above.
            let line = ns.paragraphRange(for: NSRange(location: prompt.place - 1, length: 0))
            if NSIntersectionRange(line, range).length > 0, let style = (storage.attribute(.paragraphStyle, at: line.location) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
                style.paragraphSpacing += prompt.height(columnWidth) + 2 * Self.promptGap
                storage.addAttribute(.paragraphStyle, value: style, range: line)
            }
        }
        for link in Links.all(in: string, range: range) {
            let isInFront = link.range.location < frontEnd
            let title = isInFront ? nil : titleOfLink?(link.target)
            color(Theme.faint, link.range)
            pointer(link.range)
            guard !isInFront else { continue }
            let isID = link.target.count == 12 && link.target.allSatisfy(\.isNumber)
            guard isID, let title else { color(title == nil && isID ? Theme.faint : Theme.accent, link.targetRange); continue }
            let line = ns.substring(with: ns.lineRange(for: link.range))
            guard !title.isEmpty, line.range(of: title, options: [.caseInsensitive, .diacriticInsensitive]) == nil else {
                color(Theme.accent, link.targetRange) // the writer already put the title next to the link
                continue
            }
            // Room for the title is made by widening the last bracket; NoteTextView draws the title there.
            let label = self.label(title)
            let last = NSRange(location: NSMaxRange(link.range) - 1, length: 1)
            storage.addAttributes([.linkTitle: label.string, .kern: ceil(label.size().width) + round(size * 0.5)], range: last)
        }
        for span in spans {
            let part = NSIntersectionRange(span.range, range)
            guard part.length > 0 else { continue }
            switch span.kind {
            case .variants: break
            case .thought(let thought):
                let line = ns.paragraphRange(for: NSRange(location: part.location, length: 0)), depth = depths[thought.id] ?? 0
                let isHidden = hidesGhosts && spans.contains { $0.isGhost && NSIntersectionRange($0.range, span.range) == span.range }, group = isHidden ? nil : groups[thought.id]
                guard depth > 0 || group != nil, let style = (storage.attribute(.paragraphStyle, at: line.location) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { continue }
                let inset = CGFloat(depth) * Self.step
                style.firstLineHeadIndent += inset
                style.headIndent += inset
                if let group {
                    style.paragraphSpacing += group.heights(columnWidth - inset).reduce(0, +) + 2 * Self.groupGap
                    storage.addAttribute(.group, value: group, range: line)
                }
                storage.addAttribute(.paragraphStyle, value: style, range: line)
            case .point(let numbers, let isCrossed):
                guard let used, isCrossed || !used.isDisjoint(with: numbers) else { continue }
                color(Theme.faint, part)
                // The line goes through the words, not through the space before them.
                ns.enumerateSubstrings(in: part, options: .byParagraphs) { _, line, _, _ in
                    let marker = Self.list.firstMatch(in: string, range: line).map(\.range).map(NSMaxRange) ?? line.location
                    guard marker < NSMaxRange(line) else { return }
                    storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: marker, length: NSMaxRange(line) - marker))
                }
            case .aiText: color(Theme.aiText, part)
            case .ghost(let author): color(author == .ai ? Theme.ghostAI : Theme.ghost, part)
            }
        }
        if hidesGhosts { for span in spans where span.isGhost { hide(span.range, in: storage) } }
    }

    /// Takes text out of sight without taking it out of the note. A line that is faded whole goes with the empty line after it.
    private func hide(_ span: NSRange, in storage: Styled) {
        let ns = storage.string as NSString
        var range = span
        let isWhole = (range.location == 0 || ns.character(at: range.location - 1) == 10) && (NSMaxRange(range) == ns.length || ns.character(at: NSMaxRange(range)) == 10)
        if isWhole { while NSMaxRange(range) < ns.length, range.length < span.length + 2, ns.character(at: NSMaxRange(range)) == 10 { range.length += 1 } }
        range = NSIntersectionRange(range, storage.range)
        guard range.length > 0 else { return }
        storage.addAttributes([.font: Theme.font(0.1), .foregroundColor: PlatformColor.clear], range: range)
        guard isWhole else { return }
        let style = NSMutableParagraphStyle()
        (style.minimumLineHeight, style.maximumLineHeight) = (0.01, 0.01)
        storage.addAttributes([.paragraphStyle: style, .baselineOffset: 0], range: range)
    }

    // MARK: Pictures

    package static let pictureGap: CGFloat = 10

    package func pictureSize(_ path: String) -> CGSize? {
        guard let size = images?.picture(path)?.size else { return nil }
        let scale = min(1, columnWidth / size.width, 560 / size.height)
        return CGSize(width: round(size.width * scale), height: round(size.height * scale))
    }

    /// Leaves space for a picture below the paragraph that links to it.
    private func makeRoom(for match: NSTextCheckingResult, in storage: Styled) {
        let path = (storage.string as NSString).substring(with: match.range(at: 1))
        guard match.range.location >= frontEnd, let size = pictureSize(path) else { return }
        storage.addAttributes([.picture: path, .foregroundColor: Theme.faint], range: match.range)
        let line = (storage.string as NSString).paragraphRange(for: match.range)
        guard let style = (storage.attribute(.paragraphStyle, at: line.location) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
        style.paragraphSpacing += size.height + 2 * Self.pictureGap
        storage.addAttribute(.paragraphStyle, value: style, range: line)
    }

    /// The height of pictures below the last line. A text system leaves no space after a last line without a line break.
    package func roomAtEnd(of storage: NSTextStorage) -> CGFloat {
        guard storage.length > 0, (storage.string as NSString).character(at: storage.length - 1) != 10 else { return 0 }
        var height: CGFloat = 0
        storage.enumerateAttribute(.picture, in: (storage.string as NSString).paragraphRange(for: NSRange(location: storage.length, length: 0))) { path, _, _ in
            if let path = path as? String, let size = pictureSize(path) { height += size.height + 2 * Self.pictureGap }
        }
        if let group = storage.attribute(.group, at: storage.length - 1, effectiveRange: nil) as? ThoughtGroup { height += group.heights(columnWidth).reduce(0, +) + 2 * Self.groupGap }
        return height
    }

    package func label(_ title: String) -> NSAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [.font: Theme.font(size), .foregroundColor: Theme.accent]
        let advance = max(1, ("m" as NSString).size(withAttributes: attributes).width)
        let fits = max(8, Int((maxTitleWidth / advance).rounded(.down)))
        return NSAttributedString(string: title.count > fits ? title.prefix(fits - 1) + "…" : title, attributes: attributes)
    }
}
