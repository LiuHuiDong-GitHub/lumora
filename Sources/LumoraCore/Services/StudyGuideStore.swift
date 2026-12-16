import Foundation

/// Persists the AI 导学 deck next to the PDF as the sidecar `<pdfBase>.lumora`.
/// The original PDF is never touched; these are "virtual pages".
public enum StudyGuideStore {
    public static func url(forPDF pdfURL: URL) -> URL {
        pdfURL.deletingPathExtension().appendingPathExtension("lumora")
    }

    public static func load(forPDF pdfURL: URL) -> StudyGuideDoc? {
        let file = url(forPDF: pdfURL)
        guard let data = try? Data(contentsOf: file) else { return nil }
        // The sibling file may legitimately belong to a manual notes save; only
        // treat it as a study guide when it decodes as one.
        return try? JSONDecoder().decode(StudyGuideDoc.self, from: data)
    }

    @discardableResult
    public static func save(_ doc: StudyGuideDoc, forPDF pdfURL: URL) -> Bool {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(doc)
            try data.write(to: url(forPDF: pdfURL), options: .atomic)
            return true
        } catch {
            FileHandle.standardError.write(Data("[StudyGuideStore] \(error)\n".utf8))
            return false
        }
    }
}
