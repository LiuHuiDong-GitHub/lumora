import Foundation
import Combine

/// Recently opened PDFs, persisted in `UserDefaults` and exposed to the
/// File ▸ Open Recent PDF menu.
@MainActor
public final class RecentDocuments: ObservableObject {
    public static let shared = RecentDocuments()

    private static let storageKey = "recentPDFPaths"
    private static let maxCount = 10

    @Published public private(set) var urls: [URL] = []

    private init() {
        let paths = UserDefaults.standard.stringArray(forKey: Self.storageKey) ?? []
        urls = paths.map { URL(fileURLWithPath: $0) }
    }

    /// Record an opened document (most recent first, de-duplicated).
    public func record(_ url: URL) {
        let standardized = url.standardizedFileURL
        var list = urls.filter { $0.standardizedFileURL.path != standardized.path }
        list.insert(standardized, at: 0)
        if list.count > Self.maxCount { list = Array(list.prefix(Self.maxCount)) }
        urls = list
        persist()
    }

    /// Whether this URL has already been recorded as a recent document.
    public func isKnown(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return urls.contains { $0.standardizedFileURL.path == path }
    }

    /// Remove an entry (e.g. after a failed open).
    public func remove(_ url: URL) {
        urls.removeAll { $0.standardizedFileURL.path == url.standardizedFileURL.path }
        persist()
    }

    public func clear() {
        urls = []
        persist()
    }

    /// Only the entries that still exist on disk.
    public var existing: [URL] {
        urls.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func persist() {
        UserDefaults.standard.set(urls.map(\.path), forKey: Self.storageKey)
    }
}
