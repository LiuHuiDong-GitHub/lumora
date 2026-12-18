import Foundation

/// Automatic, per-document persistence of notes (annotations, notes, bookmarks,
/// outline, AI conversations) for the `.lumora` format.
///
/// Files live in `~/Library/Application Support/Lumora/Notes/` keyed by a hash
/// of the PDF's standardized path, so the user's own folders are never touched.
/// This complements the manual File ▸ Save/Load Notes panels: the same JSON,
/// just stored automatically so a book always reopens with its work intact.
///
/// 写盘现在放到后台：一篇笔记里如果有几十张纸稿照片，JSON 里就是几十 MB 的
/// base64，`JSONEncoder` + `write` 在主线程上跑会明显卡住输入。这里改成
/// 序列化队列 + 原子替换写，主线程只负责把快照交出去。
public final class NotesRepository {
    public static let shared = NotesRepository()
    private init() {}

    /// 所有磁盘读写都在这条串行队列上，保证同一文档的写入顺序。
    private let ioQueue = DispatchQueue(label: "com.lumora.notes.io", qos: .utility)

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

    /// 异步落盘：立刻返回，序列化与写入都在后台队列。
    /// - Parameter completion: 完成回调（在主队列），`false` 表示写失败。
    public func save(_ file: LumoraNotesFile, for pdfURL: URL,
                     completion: ((Bool) -> Void)? = nil) {
        let target = url(for: pdfURL)
        let folder = directory
        ioQueue.async {
            let ok = Self.write(file, to: target, folder: folder)
            if let completion { DispatchQueue.main.async { completion(ok) } }
        }
    }

    /// 同步落盘（退出前 flush、以及需要立刻确认结果的场景用）。
    @discardableResult
    public func saveSynchronously(_ file: LumoraNotesFile, for pdfURL: URL) -> Bool {
        ioQueue.sync { Self.write(file, to: url(for: pdfURL), folder: directory) }
    }

    private static func write(_ file: LumoraNotesFile, to target: URL, folder: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(file)
            // .atomic 是「写临时文件 + rename」，中途崩溃不会留下半个 JSON。
            try data.write(to: target, options: .atomic)
            return true
        } catch {
            FileHandle.standardError.write(Data("[Notes autosave] \(error)\n".utf8))
            return false
        }
    }

    /// 读取：原子替换写保证不会读到半个文件，所以这里直接读，
    /// 不去等后台写队列（否则主线程可能被一段几十 MB 的写卡住）。
    public func load(for pdfURL: URL) -> LumoraNotesFile? {
        let file = url(for: pdfURL)
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(LumoraNotesFile.self, from: data)
    }

    public func delete(for pdfURL: URL) {
        let file = url(for: pdfURL)
        ioQueue.async { try? FileManager.default.removeItem(at: file) }
    }

    private static func fnvHex(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }
}
