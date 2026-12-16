import Foundation

/// Reading-canvas background per theme.
///
/// Persists `LumoraNotesFile` to JSON. The format is described in
/// NOTES_FORMAT.md. Kept platform-agnostic so iPad can reuse it verbatim.
public enum NotesStore {
    public static let fileExtension = "lumora"

    /// Suggested notes file path next to the PDF.
    static func suggestedURL(for pdfURL: URL?) -> URL {
        let base = (pdfURL?.deletingPathExtension().lastPathComponent) ?? "未命名"
        let dir = pdfURL?.deletingLastPathComponent()
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent(base).appendingPathExtension(fileExtension)
    }

    public static func save(_ file: LumoraNotesFile, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(file)
        try data.write(to: url, options: .atomic)
    }

    public static func load(from url: URL) throws -> LumoraNotesFile {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(LumoraNotesFile.self, from: data)
    }
}
