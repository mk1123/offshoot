import Foundation

/// What Return, Tab and Shift-Tab do in a Markdown list.
public enum Lists {
    public struct Change: Equatable {
        public struct Edit: Equatable { public var range: NSRange; public var text: String }
        /// In order. Each range is in the text left by the edits before it, so passages between them are untouched.
        public var edits: [Edit] = []
        public var selection: NSRange
    }

    private struct Item {
        var line: NSRange // without the line break
        var indent: String
        var marker: String // `-` or `3.`
        var rest: String // the space after the marker, and a checkbox
        var start: Int { line.location + ((indent + marker + rest) as NSString).length }
        var number: Int? { Int(marker.dropLast()) }
        var depth: Int { indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } }
        var markerRange: NSRange { NSRange(location: line.location + (indent as NSString).length, length: (marker as NSString).length) }
    }

    private static let pattern = try! NSRegularExpression(pattern: #"^([ \t]*)([-*+]|\d{1,9}\.)( +(?:\[[ xX]\] +)?)"#)

    private static func line(_ ns: NSString, at location: Int) -> NSRange {
        var start = 0, end = 0
        ns.getLineStart(&start, end: nil, contentsEnd: &end, for: NSRange(location: location, length: 0))
        return NSRange(location: start, length: end - start)
    }
    private static func next(_ ns: NSString, after line: NSRange) -> NSRange? {
        let after = NSMaxRange(ns.lineRange(for: line))
        return after > NSMaxRange(line) ? self.line(ns, at: after) : nil
    }
    private static func previous(_ ns: NSString, before line: NSRange) -> NSRange? { line.location > 0 ? self.line(ns, at: line.location - 1) : nil }

    private static func item(_ ns: NSString, _ line: NSRange) -> Item? {
        let text = ns.substring(with: line) as NSString
        guard let match = pattern.firstMatch(in: text as String, range: NSRange(location: 0, length: text.length)) else { return nil }
        return Item(line: line, indent: text.substring(with: match.range(at: 1)), marker: text.substring(with: match.range(at: 2)), rest: text.substring(with: match.range(at: 3)))
    }

    /// The closest item above that passes the test, within the same list.
    private static func above(_ ns: NSString, _ item: Item, where test: (Item) -> Bool) -> Item? {
        var place = previous(ns, before: item.line)
        while let line = place {
            if let found = self.item(ns, line) {
                if test(found) { return found }
                if found.depth == 0 { return nil }
            } else if line.length > 0, ![32, 9].contains(ns.character(at: line.location)) { return nil }
            place = previous(ns, before: line)
        }
        return nil
    }

    private static func sibling(_ ns: NSString, _ item: Item, below: Bool) -> Item? {
        var place = below ? next(ns, after: item.line) : previous(ns, before: item.line)
        while let line = place, line.length > 0 {
            if let found = self.item(ns, line) {
                if found.depth == item.depth { return found }
                if found.depth < item.depth { return nil }
            } else if ![32, 9].contains(ns.character(at: line.location)) { return nil }
            place = below ? next(ns, after: line) : previous(ns, before: line)
        }
        return nil
    }

    // MARK: Return

    /// Return in a list item. Nil means an ordinary new line.
    public static func newline(in text: String, selection: NSRange) -> Change? {
        let ns = text as NSString
        guard let item = item(ns, line(ns, at: selection.location)), selection.location >= item.start else { return nil }
        let isEmpty = ns.substring(with: NSRange(location: item.start, length: NSMaxRange(item.line) - item.start)).allSatisfy(\.isWhitespace)
        if isEmpty, selection.length == 0 {
            // An empty nested item moves out one level. An empty outer item ends the list.
            if item.depth > 0, let change = outdent(ns, item, selection) { return change }
            return Change(edits: [.init(range: item.line, text: "")], selection: NSRange(location: item.line.location, length: 0))
        }
        // Lists numbered 1. 1. 1. stay that way.
        let repeats = item.number != nil && [sibling(ns, item, below: false), sibling(ns, item, below: true)].contains { $0?.number == item.number }
        let marker = item.number.map { repeats ? item.marker : "\($0 + 1)." } ?? item.marker
        let rest = item.rest.contains("[") ? " [ ] " : item.rest
        let added = "\n" + item.indent + marker + rest
        // Spaces at the caret would otherwise start the new item.
        var range = selection
        while NSMaxRange(range) < NSMaxRange(item.line), ns.character(at: NSMaxRange(range)) == 32 { range.length += 1 }
        let caret = selection.location + (added as NSString).length
        let change = Change(edits: [.init(range: range, text: added)], selection: NSRange(location: caret, length: 0))
        return item.number == nil || repeats ? change : renumbered(change, in: ns, from: caret)
    }

    // MARK: Deleting lines

    /// Taking out lines above or in a numbered list, with the edits that make the numbers after them follow on. The first edit is the deletion itself. Nil when no number changes.
    public static func deletion(in text: String, of range: NSRange, with new: String = "") -> Change? {
        let ns = text as NSString
        guard range.length > 0, NSMaxRange(range) <= ns.length, ns.substring(with: range).contains(where: \.isNewline), !new.contains(where: \.isNewline) else { return nil }
        let after = ns.replacingCharacters(in: range, with: new) as NSString, delta = (new as NSString).length - range.length
        // The first item below what was taken out. The line where that was may hold it, or what is left of the line above.
        var place: NSRange? = line(after, at: range.location)
        if let line = place, line.location < range.location || item(after, line) == nil { place = next(after, after: line) }
        while let line = place, line.length == 0 { place = next(after, after: line) }
        guard let found = place, let first = item(after, found), let own = item(ns, NSRange(location: found.location - delta, length: found.length)) else { return nil }
        // The items it followed, the closest first.
        var before: [Item] = [], last = own, seen = previous(ns, before: own.line), crossesBlank = false
        while let line = seen {
            defer { seen = previous(ns, before: line) }
            if line.length == 0 { crossesBlank = true; continue }
            guard let above = item(ns, line) else {
                if [32, 9].contains(ns.character(at: line.location)) { continue }
                break
            }
            if above.depth < own.depth { break }
            guard above.depth == own.depth else { continue }
            if crossesBlank, above.number == nil || above.number.map({ $0 + 1 }) != last.number { break }
            (last, crossesBlank) = (above, false)
            before.append(above)
        }
        // Lists numbered 1. 1. 1. stay that way.
        if let number = first.number, before.first?.number == number || sibling(after, first, below: true)?.number == number || sibling(after, first, below: false)?.number == number { return nil }
        let left = before.first { !NSLocationInRange($0.markerRange.location, range) }
        let start = left.map { $0.number.map { $0 + 1 } } ?? before.last?.number
        let caret = range.location + (new as NSString).length
        let change = renumbered(Change(edits: [.init(range: range, text: new)], selection: NSRange(location: caret, length: 0)), in: ns, from: found.location, start: start)
        return change.edits.count > 1 ? change : nil
    }

    // MARK: Tab and Shift-Tab

    /// Moves the items in the selection in or out one level. Nil when the selection does not start in a list.
    public static func shift(in text: String, selection: NSRange, inward: Bool) -> Change? {
        let ns = text as NSString
        guard let first = item(ns, line(ns, at: selection.location)) else { return nil }
        if selection.length == 0 || NSMaxRange(selection) <= NSMaxRange(first.line) {
            return (inward ? indent(ns, first, selection) : outdent(ns, first, selection)) ?? Change(selection: selection)
        }
        var lines: [NSRange] = [], place: NSRange? = first.line
        while let line = place, line.location < NSMaxRange(selection) { lines.append(line); place = next(ns, after: line) }
        var change = Change(selection: selection)
        for line in lines.reversed() where line.length > 0 {
            if inward { add(.init(range: NSRange(location: line.location, length: 0), text: "    "), to: &change) }
            else { add(.init(range: NSRange(location: line.location, length: leading(ns, line, upTo: 4)), text: ""), to: &change) }
        }
        return change
    }

    private static func indent(_ ns: NSString, _ item: Item, _ selection: NSRange) -> Change? {
        // There must be an item to go under.
        guard let parent = sibling(ns, item, below: false) else { return nil }
        let added = item.indent.contains("\t") ? "\t" : "    "
        var marker = item.marker
        // It takes the kind of marker used by the items it joins.
        var child: Item?
        var place = previous(ns, before: item.line)
        while let line = place, line.location > parent.line.location { if let found = self.item(ns, line) { child = found }; place = previous(ns, before: line) }
        if let child { marker = child.number == nil ? child.marker : "1." } else if item.number != nil { marker = "1." }
        return moved(ns, item, indent: item.indent + added, marker: marker, selection)
    }

    private static func outdent(_ ns: NSString, _ item: Item, _ selection: NSRange) -> Change? {
        guard item.depth > 0 else { return nil }
        let parent = above(ns, item) { $0.depth < item.depth }
        let marker = parent.map { parent in parent.number.map { "\($0 + 1)." } ?? parent.marker } ?? item.marker
        return moved(ns, item, indent: parent?.indent ?? "", marker: marker, selection)
    }

    /// Gives an item a new place in the list. Everything nested under it goes along.
    private static func moved(_ ns: NSString, _ item: Item, indent: String, marker: String, _ selection: NSRange) -> Change {
        var change = Change(selection: selection)
        var below: [NSRange] = [], place = next(ns, after: item.line)
        while let line = place, line.length > 0, leading(ns, line, upTo: .max) > (item.indent as NSString).length { below.append(line); place = next(ns, after: line) }
        let old = (item.indent as NSString).length, new = (indent as NSString).length
        for line in below.reversed() {
            if new > old { add(.init(range: NSRange(location: line.location, length: 0), text: String(indent.dropFirst(old))), to: &change) }
            else { add(.init(range: NSRange(location: line.location, length: leading(ns, line, upTo: old - new)), text: ""), to: &change) }
        }
        add(.init(range: item.markerRange, text: marker), to: &change)
        add(.init(range: NSRange(location: item.line.location, length: old), text: indent), to: &change)
        change.selection.location = max(change.selection.location, item.line.location)
        return renumbered(change, in: ns, from: item.line.location, isMoved: true)
    }

    private static func leading(_ ns: NSString, _ line: NSRange, upTo most: Int) -> Int {
        var count = 0
        while count < line.length, count < most, [32, 9].contains(ns.character(at: line.location + count)) { count += 1 }
        return count
    }

    // MARK: Numbers

    /// Adds the edits that make numbers follow on again, in the list around a place. `start` is the number for the item there when nothing directly above it gives one.
    private static func renumbered(_ change: Change, in old: NSString, from location: Int, isMoved: Bool = false, start: Int? = nil) -> Change {
        var change = change
        var ns = old
        for edit in change.edits { ns = ns.replacingCharacters(in: edit.range, with: edit.text) as NSString }
        let changed = line(ns, at: min(location, ns.length))
        // The start of the list: the outermost item above, with no blank line between.
        var top = changed
        while let line = previous(ns, before: top), line.length > 0, item(ns, line) != nil || [32, 9].contains(ns.character(at: line.location)) { top = line }
        var last: [Int: (number: Int, was: Int)] = [:]
        var edits: [Change.Edit] = []
        var place: NSRange? = top
        var afterBlank = false
        while let line = place {
            defer { place = next(ns, after: line) }
            guard line.length > 0 else { afterBlank = true; continue }
            guard let item = item(ns, line) else {
                if [32, 9].contains(ns.character(at: line.location)), !afterBlank { continue }
                break
            }
            let depth = item.depth
            if afterBlank {
                // After a blank line, a list goes on only when its number does.
                guard let number = item.number, number > 1, let was = last[depth]?.was, number == was || number == was + 1 else { break }
                afterBlank = false
            }
            last = last.filter { $0.key <= depth }
            guard let number = item.number else { last[depth] = nil; continue }
            let right = last[depth].map { $0.number + 1 } ?? (line.location != changed.location ? number : start ?? (isMoved && depth > 0 ? 1 : number))
            // Only what follows the change is touched.
            let isAfter = line.location >= changed.location
            last[depth] = (isAfter ? right : number, number)
            if isAfter, right != number { edits.append(.init(range: item.markerRange, text: "\(right).")) }
        }
        for edit in edits.reversed() { add(edit, to: &change) }
        return change
    }

    /// Adds an edit and moves the selection with it.
    private static func add(_ edit: Change.Edit, to change: inout Change) {
        let delta = (edit.text as NSString).length - edit.range.length
        guard delta != 0 || edit.range.length > 0 else { return }
        change.edits.append(edit)
        func moved(_ place: Int) -> Int { place >= NSMaxRange(edit.range) ? place + delta : min(place, edit.range.location + (edit.text as NSString).length) }
        let start = moved(change.selection.location), end = moved(NSMaxRange(change.selection))
        change.selection = NSRange(location: start, length: end - start)
    }
}
