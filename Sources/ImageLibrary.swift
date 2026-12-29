import AppKit
import ImageIO
import UniformTypeIdentifiers

/// An image as placed in a note: its file and the size it is drawn at.
final class MarkdownImage: NSObject {
    let url: URL
    let size: CGSize
    let library: ImageLibrary

    init(url: URL, size: CGSize, library: ImageLibrary) {
        self.url = url
        self.size = size
        self.library = library
    }
}

/// Image files stored in "images" beside the notes. Nothing is read until a note shows an image.
final class ImageLibrary {
    static let folder = "images"
    let directory: URL
    private let pictures = NSCache<NSURL, NSImage>()
    private var sizes: [URL: CGSize] = [:]

    init(notesDirectory: URL) {
        directory = notesDirectory.appending(path: Self.folder, directoryHint: .isDirectory)
        pictures.countLimit = 20
    }

    /// Stores image data and returns its file name, or nil if the data isn't a readable image.
    func add(_ data: Data) throws -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }) else { return nil }
        var bytes = data
        var name = UUID().uuidString
        let kept: [UTType: String] = [.png: "png", .jpeg: "jpg", .gif: "gif", .heic: "heic", .webP: "webp"]
        if let suffix = kept[type] {
            name += "." + suffix
        } else {
            guard let png = Self.png(from: source) else { return nil }
            bytes = png
            name += ".png"
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try bytes.write(to: directory.appending(path: name), options: .atomic)
        return name
    }

    private static func png(from source: CGImageSource) -> Data? {
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImageFromSource(output, source, 0, nil) // keeps resolution and orientation
        return CGImageDestinationFinalize(output) ? data as Data : nil
    }

    func image(named name: String, fitting width: CGFloat) -> MarkdownImage? {
        let url = directory.appending(path: name)
        guard let natural = naturalSize(url) else { return nil }
        let scale = min(1, max(width, 40) / natural.width, 480 / natural.height)
        let size = CGSize(width: max(1, (natural.width * scale).rounded(.down)), height: max(1, (natural.height * scale).rounded(.down)))
        return MarkdownImage(url: url, size: size, library: self)
    }

    /// Size in points, so Retina screenshots appear at the size they had on screen.
    private func naturalSize(_ url: URL) -> CGSize? {
        if let known = sizes[url] { return known }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? CGFloat, width > 0,
              let height = info[kCGImagePropertyPixelHeight] as? CGFloat, height > 0 else { return nil }
        let scale = max(1, (info[kCGImagePropertyDPIWidth] as? CGFloat ?? 72) / 72)
        let sideways = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        let size = CGSize(width: (sideways ? height : width) / scale, height: (sideways ? width : height) / scale)
        sizes[url] = size
        return size
    }

    /// A copy scaled for display, so large photos stay cheap to draw.
    func picture(_ url: URL) -> NSImage? {
        if let cached = pictures.object(forKey: url as NSURL) { return cached }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 2048]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let picture = NSImage(cgImage: image, size: .zero)
        pictures.setObject(picture, forKey: url as NSURL)
        return picture
    }

    /// Puts the full-size image on the pasteboard.
    func copy(_ url: URL, to pasteboard: NSPasteboard) throws {
        let data = try Data(contentsOf: url)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let png = url.pathExtension == "png" ? data : Self.png(from: source) else { throw CocoaError(.fileReadCorruptFile) }
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff = NSImage(data: data)?.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    /// Moves images that no text mentions to the Trash. Recent ones are left alone in case they are still being placed.
    func trashUnused(texts: () throws -> [String], now: Date = Date()) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let old = files.filter { url in
            guard UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
                  let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return false }
            return now.timeIntervalSince(modified) > 3600
        }
        guard !old.isEmpty, let texts = try? texts() else { return }
        for url in old where !texts.contains(where: { $0.contains(url.lastPathComponent) }) {
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    }

    // MARK: Reading a pasteboard

    /// Whether there may be an image to paste. Looks only at the types, not the contents.
    static func mayHaveImage(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: [.fileURL, .png, .tiff] + NSImage.imageTypes.map { .init($0) }) != nil
    }

    static func images(on pasteboard: NSPasteboard) -> [Data] {
        // Files come first: for those, Finder also offers a picture of the icon.
        if pasteboard.availableType(from: [.fileURL]) != nil {
            let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true,
                                                                .urlReadingContentsConformToTypes: [UTType.image.identifier]]
            let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
            return urls.compactMap { try? Data(contentsOf: $0) }
        }
        // Office apps add a picture of copied text; the text is what's wanted. Browsers add an image's address.
        if let string = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !string.isEmpty {
            let isAddress = !string.contains(where: \.isWhitespace) && ["http", "https", "data", "file"].contains(URL(string: string)?.scheme)
            if !isAddress { return [] }
        }
        for type in [UTType.gif, .png, .jpeg, .heic, .webP, .tiff] {
            if let data = pasteboard.data(forType: .init(type.identifier)) { return [data] }
        }
        return []
    }
}
