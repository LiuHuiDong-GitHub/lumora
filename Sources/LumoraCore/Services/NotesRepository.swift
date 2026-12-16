import Foundation

/// Automatic, per-document persistence of notes (annotations, notes, bookmarks,
/// outline, AI conversations) for the `.lumora` format.
///
/// Files live in `~/Library/Application Support/Lumora/Notes/` keyed by a hash
/// of the PDF's standardized path, so the user's own folders are never touched.
/// This complements the manual File ▸ Save/Load Notes panels: the same JSON,
/// just stored automatically so a book always reopens with its work intact.
public final class NotesRepository {
    public static let shared = NotesRepository()
    private init() {}

    private var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Lumora/Notes", isDirectory: true)
    }

    /// Stable key for a PDF URL (path-only, so it survives file size / mtime
    /// changes; the base name is kept in the filename for human readability).
    private func key(for url: URL) -> String {
        NotesRepository.fnvHex(url.standardizedFileURL.path)
    }

    private func fileName(for url: URL) -> String {
        let base = url.deletingPathExtension().lastPathComponent
        let safe = base.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = safe.isEmpty ? "document" : String(safe.prefix(60))
        return "\(stem)-\(key(for: url)).\(NotesStore.fileExtension)"
    }

    /// Application-Support location where this PDF's notes are (or would be) kept.
    public func url(for pdfURL: URL) -> URL {
        directory.appendingPathComponent(fileName(for: pdfURL))
    }

    public func hasNotes(for pdfURL: URL) -> Bool {
        FileManager.default.fileExists(atPath: url(for: pdfURL).path)
    }

    @discardableResult
    public func save(_ file: LumoraNotesFile, for pdfURL: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(file)
            try data.write(to: url(for: pdfURL), options: .atomic)
            return true
        } catch {
            FileHandle.standardError.write(Data("[Notes autosave] \(error)\n".utf8))
            return false
        }
    }

    public func load(for pdfURL: URL) -> LumoraNotesFile? {
        let file = url(for: pdfURL)
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(LumoraNotesFile.self, from: data)
    }

    public func delete(for pdfURL: URL) {
        try? FileManager.default.removeItem(at: url(for: pdfURL))
    }

    private static func fnvHex(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }
}
