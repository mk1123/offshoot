#if canImport(AppKit)
import AppKit
package typealias PlatformImage = NSImage
#else
import UIKit
package typealias PlatformImage = UIImage
#endif
import ImageIO

/// The pictures that notes link to, read from the notes folder. Pictures are read off the main thread, and `onLoad` says when one arrived.
package final class NoteImages {
    package struct Picture { package let size: CGSize; package fileprivate(set) var image: PlatformImage? }

    package var onLoad: (() -> Void)?
    private let folder: URL
    /// Another app syncs the folder, so reading a file may wait for a download.
    private let isShared: Bool
    private var pictures: [String: Picture] = [:]
    private var asked: Set<String> = []
    private let queue = OperationQueue()

    package init(folder: URL, isShared: Bool) {
        (self.folder, self.isShared) = (folder, isShared)
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
    }

    /// The picture at a path in the folder; nil when there is none or it has not been read yet.
    package func picture(_ path: String) -> Picture? {
        guard asked.insert(path).inserted else { return pictures[path] }
        let names = [path, path.removingPercentEncoding ?? path].map { folder.appendingPathComponent($0).standardizedFileURL }
        guard let url = names.first(where: { $0.path.hasPrefix(folder.standardizedFileURL.path + "/") && (isShared || FileManager.default.fileExists(atPath: $0.path)) }) else { asked.remove(path); return nil }
        if !isShared { pictures[path] = Self.size(url).map { Picture(size: $0, image: nil) } }
        let isShared = isShared
        queue.addOperation { [weak self] in
            var found: Picture?
            func read(_ url: URL) { if let size = Self.size(url) { found = Picture(size: size, image: Self.image(url)) } }
            if isShared { NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: nil, byAccessor: read) } else { read(url) }
            DispatchQueue.main.async {
                guard let self, let found else { return }
                self.pictures[path] = found
                self.onLoad?()
            }
        }
        return pictures[path]
    }

    /// Lets pictures that were missing or have changed be read again.
    package func forget() { asked = asked.filter { pictures[$0]?.image != nil } }

    private static func source(_ url: URL) -> CGImageSource? { CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) }

    private static func size(_ url: URL) -> CGSize? {
        guard let source = source(url), let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = about[kCGImagePropertyPixelWidth] as? CGFloat, let height = about[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0 else { return nil }
        // Screenshots have two pixels for each point.
        let scale: CGFloat = url.lastPathComponent.contains("@2x") || (about[kCGImagePropertyDPIWidth] as? CGFloat ?? 72) >= 144 ? 2 : 1
        let isTurned = (about[kCGImagePropertyOrientation] as? Int ?? 1) > 4
        return CGSize(width: (isTurned ? height : width) / scale, height: (isTurned ? width : height) / scale)
    }

    private static func image(_ url: URL) -> PlatformImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 1800] as CFDictionary
        guard let source = source(url), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        #if canImport(AppKit)
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        #else
        return UIImage(cgImage: image)
        #endif
    }
}
