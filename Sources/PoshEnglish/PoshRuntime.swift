import AppKit

/// Lets Siri and Shortcuts actions reach the running app.
@MainActor
enum PoshRuntime {
    static weak var monitor: SystemWritingMonitor?
    static weak var mainWindow: MainWindowController?
    static var showMainWindow: (() -> Void)?

    /// The `.runner` folder beside a development build (`…/dist/PoshEnglish.app`).
    /// Nil for an installed copy, so that its preview and self-test aids
    /// never read or write anywhere near where the app happens to live.
    static var developmentFolder: URL? {
        let dist = Bundle.main.bundleURL.deletingLastPathComponent()
        guard dist.lastPathComponent == "dist" else { return nil }
        let folder = dist.deletingLastPathComponent().appendingPathComponent(".runner", isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return folder
    }
}
