import Foundation

struct NoteSummary {
    let url: URL
    let modified: Date
    let title: String
    let snippet: String
}

/// One UTF-8 Markdown file per note. There is no index or database, so nothing has to load at launch.
struct NoteStore {
    let directory: URL
    let images: ImageLibrary

    init() {
        if let override = ProcessInfo.processInfo.environment["QUICKNOTE_DIR"] {
            directory = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            directory = URL.applicationSupportDirectory.appending(path: "QuickNote/Notes", directoryHint: .isDirectory)
        }
        images = ImageLibrary(notesDirectory: directory)
    }

    func newURL() -> URL { directory.appending(path: UUID().uuidString + ".md") }

    func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    func trash(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    /// Newest first. Only the start of each file is read unless a search needs all of it.
    func list(matching query: String = "") -> [NoteSummary] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)) ?? []
        return files.compactMap { url -> NoteSummary? in
            guard url.pathExtension == "md" else { return nil }
            if !query.isEmpty {
                guard let text = try? read(url), Markdown.withoutImages(text).localizedStandardContains(query) else { return nil }
            }
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            let head = String(decoding: (try? handle.read(upToCount: 1024)) ?? Data(), as: UTF8.self)
            let lines = Self.leadingLines(of: head, max: 2)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return NoteSummary(url: url, modified: modified ?? .distantPast,
                               title: lines.first ?? Self.fallbackTitle(head), snippet: lines.count > 1 ? lines[1] : "")
        }
        .sorted { $0.modified > $1.modified }
    }

    static func title(of text: String) -> String { leadingLines(of: text, max: 1).first ?? fallbackTitle(text) }
    private static func fallbackTitle(_ text: String) -> String { text.contains("](images/") ? "Image" : "Untitled" }

    /// Moves images that no note uses any more to the Trash.
    func trashUnusedImages() {
        images.trashUnused(texts: {
            // If any note can't be read, nothing is removed.
            try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "md" }.map(read)
        })
    }

    /// The first non-blank lines, without their Markdown marks.
    private static func leadingLines(of text: String, max: Int) -> [String] {
        var result: [String] = []
        text.enumerateLines { line, stop in
            guard let plain = Markdown.plain(line) else { return }
            result.append(String(plain.prefix(120)))
            stop = result.count == max
        }
        return result
    }
}
