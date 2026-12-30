import Foundation
import ImageIO
import UniformTypeIdentifiers

extension NoteStore {
    struct NotAPicture: LocalizedError { var errorDescription: String? { "The file isn’t a picture Offshoot can read." } }

    /// Puts a picture in the notes folder, and returns the path that a note links to. One that is in the folder already stays where it is.
    public func addPicture(at url: URL) throws -> String {
        let root = folder.resolvingSymlinksInPath().path + "/", place = url.resolvingSymlinksInPath().path
        if place.hasPrefix(root) {
            let path = String(place.dropFirst(root.count))
            return path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "()"))) ?? path
        }
        return try add(Data(contentsOf: url), named: url.deletingPathExtension().lastPathComponent)
    }

    /// Puts a picture that has no name, such as a copied screenshot, in the notes folder.
    public func addPicture(_ data: Data) throws -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        return try add(data, named: "pasted-" + format.string(from: Date()))
    }

    private func add(_ data: Data, named name: String) throws -> String {
        let (data, ending) = try Self.forTheWeb(data)
        // The website allows only these characters in a picture's name.
        let latin = name.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? name
        let plain = latin.replacingOccurrences(of: "[^A-Za-z0-9._@-]+", with: "-", options: .regularExpression)
            .replacingOccurrences(of: "-{2,}", with: "-", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        let stem = plain.isEmpty ? "picture" : plain, media = folder.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        var file = "\(stem).\(ending)", number = 2
        while FileManager.default.fileExists(atPath: media.appendingPathComponent(file).path) {
            if (try? Data(contentsOf: media.appendingPathComponent(file))) == data { return "media/" + file }
            file = "\(stem)-\(number).\(ending)"
            number += 1
        }
        try data.write(to: media.appendingPathComponent(file), options: .withoutOverwriting)
        return "media/" + file
    }

    /// Browsers do not all show other kinds, such as an iPhone's HEIC photos, so those become JPEG, or PNG when nothing may be lost.
    private static func forTheWeb(_ data: Data) throws -> (Data, ending: String) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0, let name = CGImageSourceGetType(source) as String?,
              let type = UTType(name), type.conforms(to: .image) else { throw NotAPicture() }
        let kept: [UTType: String] = [.jpeg: "jpg", .png: "png", .gif: "gif", .webP: "webp"]
        if let ending = kept[type] { return (data, ending) }
        let new: UTType = type == .tiff || type == .bmp ? .png : .jpeg, made = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(made, new.identifier as CFString, 1, nil) else { throw NotAPicture() }
        CGImageDestinationAddImageFromSource(destination, source, 0, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw NotAPicture() }
        return (made as Data, kept[new]!)
    }
}
