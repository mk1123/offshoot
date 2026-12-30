import Foundation

/// Finds copied words in the text of a page. Spacing and signs differ there, and a page may have small additions such as numbers of footnotes.
public enum Locating {
    private static func letters(_ text: String) -> (letters: [UInt16], places: [Int]) {
        var letters: [UInt16] = [], places: [Int] = []
        for (index, unit) in (text as NSString).lowercased.utf16.enumerated() {
            if let scalar = Unicode.Scalar(unit), !CharacterSet.alphanumerics.contains(scalar) { continue }
            letters.append(unit)
            places.append(index)
        }
        return (letters, places)
    }

    private static func find(_ needle: ArraySlice<UInt16>, in text: [UInt16], from start: Int = 0) -> Int? {
        guard let first = needle.first, text.count >= needle.count else { return nil }
        var index = start
        while index <= text.count - needle.count {
            if text[index] == first, text[index..<(index + needle.count)].elementsEqual(needle) { return index }
            index += 1
        }
        return nil
    }

    public static func range(of quote: String, in text: String) -> NSRange? {
        let (wanted, _) = letters(quote), (all, places) = letters(text)
        guard wanted.count >= 3, places.last.map({ $0 < (text as NSString).length }) == true else { return nil }
        func range(_ start: Int, _ end: Int) -> NSRange { NSRange(location: places[start], length: places[end - 1] - places[start] + 1) }
        if let start = find(wanted[...], in: all) { return range(start, start + wanted.count) }
        // Otherwise from the first part of it that is there to the last.
        let part = 24
        guard wanted.count > 2 * part else { return nil }
        let found = (Array(stride(from: 0, to: wanted.count - part, by: 6)) + [wanted.count - part]).compactMap { offset in find(wanted[offset..<(offset + part)], in: all).map { (offset, $0) } }
        guard found.count > 1, let first = found.first, let last = found.last, last.1 > first.1, last.1 - first.1 < wanted.count * 7 / 5 else { return nil }
        return range(first.1, last.1 + part)
    }
}
