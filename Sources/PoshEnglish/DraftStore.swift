import Foundation

/// Keeps the Draft tab's text between launches, in a file only you can read:
/// ~/Library/Application Support/PoshEnglish/Draft.txt. Clearing the draft
/// removes the file. Nothing from other apps or the Rewrite tab is stored.
enum DraftStore {
    /// Longer drafts are not kept.
    static let longestDraft = 200_000

    private static var url: URL? {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("PoshEnglish", isDirectory: true)
            .appendingPathComponent("Draft.txt")
    }

    static func load() -> String? {
        guard let url,
              let data = try? Data(contentsOf: url),
              data.count <= longestDraft * 4 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ text: String) {
        guard let url else { return }
        let manager = FileManager.default
        guard !text.isEmpty, text.utf16.count <= longestDraft else {
            try? manager.removeItem(at: url)
            return
        }
        do {
            let folder = url.deletingLastPathComponent()
            try manager.createDirectory(
                at: folder,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            // Private even if the folder was made earlier with looser settings.
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try Data(text.utf8).write(to: url, options: [.atomic])
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // A draft that cannot be saved is simply not there next time.
        }
    }
}
