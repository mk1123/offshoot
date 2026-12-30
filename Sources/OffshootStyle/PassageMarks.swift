#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import OffshootCore

/// Draws what the letters themselves cannot show: underlines and dots for versions, and the titles of linked notes.
package struct PassageMarks {
    let layout: NSLayoutManager
    let container: NSTextContainer
    let origin: CGPoint
    let style: MarkdownStyle
    let storage: NSTextStorage

    package init(layout: NSLayoutManager, container: NSTextContainer, origin: CGPoint, style: MarkdownStyle, storage: NSTextStorage) {
        (self.layout, self.container, self.origin, self.style, self.storage) = (layout, container, origin, style, storage)
    }

    private var string: NSString { storage.string as NSString }
    private var context: CGContext? {
        #if canImport(AppKit)
        NSGraphicsContext.current?.cgContext
        #else
        UIGraphicsGetCurrentContext()
        #endif
    }

    /// The part of a passage on each of its lines, and that line's baseline.
    package func lines(of range: NSRange) -> [(rect: CGRect, baseline: CGFloat)] {
        let ns = string
        guard NSMaxRange(range) <= ns.length else { return [] }
        var found: [(CGRect, CGFloat)] = []
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        layout.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, line, _ in
            var part = layout.characterRange(forGlyphRange: NSIntersectionRange(line, glyphs), actualGlyphRange: nil)
            while part.length > 0, [10, 13, 32].contains(ns.character(at: NSMaxRange(part) - 1)) { part.length -= 1 }
            guard part.length > 0 else { return }
            let own = layout.glyphRange(forCharacterRange: part, actualCharacterRange: nil)
            let box = layout.boundingRect(forGlyphRange: own, in: container)
            found.append((CGRect(x: box.minX + origin.x, y: fragment.minY + origin.y, width: box.width, height: fragment.height),
                          origin.y + fragment.minY + layout.location(forGlyphAt: own.location).y))
        }
        return found
    }

    package func isWholeParagraph(_ range: NSRange) -> Bool {
        let start = NSRange(location: range.location, length: 0)
        guard Passage.paragraph.range(around: start, in: storage.string) == range else { return string.substring(with: range).contains(where: \.isNewline) }
        return Passage.sentence.range(around: start, in: storage.string) != range
    }

    /// A line in the margin beside each whole paragraph that has versions.
    package func drawMarginLines() {
        Theme.underline.setFill()
        for span in style.spans where span.variants != nil && span.range.length > 0 && isWholeParagraph(span.range) {
            let lines = lines(of: span.range)
            guard let first = lines.first, let last = lines.last else { continue }
            context?.fill(CGRect(x: origin.x - 14, y: round(first.baseline - style.size * 0.8), width: 1, height: round(last.baseline - first.baseline + style.size)))
        }
    }

    /// An underline below each passage that has versions, with a dot for each one.
    package func drawVersions(in visible: NSRange) {
        let gap: CGFloat = 6
        for span in style.spans {
            guard let variants = span.variants, span.range.length > 0, NSIntersectionRange(span.range, visible).length > 0 else { continue }
            let lines = lines(of: span.range)
            guard let last = lines.last else { continue }
            let holdsOthers = style.spans.contains { $0.variants != nil && $0.range != span.range && NSIntersectionRange($0.range, span.range) == $0.range && $0.range.length > 0 }
            let drop = round(style.size * 0.38) + (holdsOthers ? 3 : 0)
            let dots = CGFloat(variants.count) * gap
            let hasRoom = last.rect.width >= dots + 24
            Theme.underline.setFill()
            if !isWholeParagraph(span.range) {
                for line in lines {
                    let isLast = line.baseline == last.baseline
                    context?.fill(CGRect(x: line.rect.minX, y: line.baseline + drop, width: line.rect.width - (isLast && hasRoom ? dots + 3 : 0), height: 1))
                }
            }
            let start = hasRoom ? last.rect.maxX - dots + gap / 2 : last.rect.midX - dots / 2 + gap / 2
            for index in 0..<variants.count {
                let author = index < variants.showing ? variants.before[index].author : index == variants.showing ? variants.author : variants.after[index - variants.showing - 1].author
                let radius: CGFloat = index == variants.showing ? 2 : 1.5
                let dot = CGRect(x: start + CGFloat(index) * gap - radius, y: last.baseline + drop + (hasRoom ? 0.5 : 4.5) - radius, width: 2 * radius, height: 2 * radius)
                (index == variants.showing ? Theme.accent : Theme.dot).setFill()
                if author == .ai { context?.fill(dot) } else { context?.fillEllipse(in: dot) }
            }
        }
    }

    /// Pictures, each below the paragraph that links to it.
    package func drawPictures(in area: CGRect) {
        var below: [Int: CGFloat] = [:]
        storage.enumerateAttribute(.picture, in: NSRange(location: 0, length: storage.length)) { path, range, _ in
            guard let path = path as? String, let size = style.pictureSize(path) else { return }
            let line = string.paragraphRange(for: range)
            let last = NSMaxRange(line) > line.location && [10, 13].contains(string.character(at: NSMaxRange(line) - 1)) ? NSMaxRange(line) - 1 : NSMaxRange(line)
            let used = layout.lineFragmentUsedRect(forGlyphAt: layout.glyphIndexForCharacter(at: max(line.location, last - 1)), effectiveRange: nil)
            let y = (below[line.location] ?? origin.y + used.maxY) + MarkdownStyle.pictureGap
            below[line.location] = y + size.height + MarkdownStyle.pictureGap
            let place = CGRect(origin: CGPoint(x: origin.x, y: round(y)), size: size)
            guard place.intersects(area) else { return }
            guard let image = style.images?.picture(path)?.image, let context else { return }
            context.saveGState()
            context.addPath(CGPath(roundedRect: place, cornerWidth: 5, cornerHeight: 5, transform: nil))
            context.clip()
            #if canImport(AppKit)
            image.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            #else
            image.draw(in: place)
            #endif
            context.restoreGState()
        }
    }

    /// The titles of linked notes, after links that only show an ID.
    package func drawLinkTitles(in visible: NSRange) {
        storage.enumerateAttribute(.linkTitle, in: visible) { title, range, _ in
            guard let title = title as? String else { return }
            let index = NSMaxRange(range) - 1
            let glyph = layout.glyphIndexForCharacter(at: index)
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil), spot = layout.location(forGlyphAt: glyph)
            let own = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: NSRange(location: index, length: 1)))
            own.removeAttribute(.kern, range: NSRange(location: 0, length: 1))
            let label = style.label(title)
            guard let font = label.attribute(.font, at: 0, effectiveRange: nil) as? PlatformFont else { return }
            label.draw(at: CGPoint(x: origin.x + line.minX + spot.x + own.size().width + round(style.size * 0.4), y: origin.y + line.minY + spot.y - font.ascender))
        }
    }
}
