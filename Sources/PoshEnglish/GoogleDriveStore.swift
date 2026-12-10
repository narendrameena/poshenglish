import AppKit
import Darwin
import Foundation

enum GoogleDriveStore {
    enum SaveError: LocalizedError {
        case driveUnavailable
        case cannotCreateFolder
        case unsafePath

        var errorDescription: String? {
            switch self {
            case .driveUnavailable:
                "Google Drive for Desktop is not mounted. Install Google Drive or open its mounted volume."
            case .cannotCreateFolder:
                "PoshEnglish could not create its folder in Google Drive."
            case .unsafePath:
                "The Google Drive save location contains an unsafe symbolic link or is owned by another account."
            }
        }
    }

    static func save(_ text: String) throws -> URL {
        let folder = try driveFolder()
        let myDrive = folder.appendingPathComponent("My Drive", isDirectory: true)
        try validateDirectory(folder)
        try validateDirectory(myDrive)
        let poshFolder = myDrive.appendingPathComponent("PoshEnglish", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: poshFolder,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
        } catch CocoaError.fileWriteFileExists {
            // The existing directory is validated immediately below.
        } catch {
            throw SaveError.cannotCreateFolder
        }
        try validateDirectory(poshFolder)

        let timestamp = Date.now.formatted(
            Date.FormatStyle()
                .year(.defaultDigits)
                .month(.twoDigits)
                .day(.twoDigits)
                .hour(.twoDigits(amPM: .omitted))
                .minute(.twoDigits)
                .second(.twoDigits)
        ).replacingOccurrences(of: ":", with: "-")
        let data = Data(text.utf8)
        let url = poshFolder.appendingPathComponent(
            "Polished \(timestamp)-\(UUID().uuidString.prefix(6)).txt"
        )
        let descriptor = url.path.withCString {
            open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        }
        guard descriptor >= 0 else {
            throw SaveError.cannotCreateFolder
        }
        // The file is closed here, once, whatever happens.
        defer { close(descriptor) }
        do {
            try FileHandle(fileDescriptor: descriptor, closeOnDealloc: false).write(contentsOf: data)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        return url
    }

    private static func driveFolder() throws -> URL {
        let cloudStorage = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/CloudStorage", isDirectory: true)
        let entries = try? FileManager.default.contentsOfDirectory(
            at: cloudStorage,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        guard let drive = entries?.first(where: {
            $0.lastPathComponent.hasPrefix("GoogleDrive-")
        }) else {
            throw SaveError.driveUnavailable
        }
        try validateDirectory(drive)
        return drive
    }

    private static func validateDirectory(_ url: URL) throws {
        var metadata = stat()
        guard lstat(url.path, &metadata) == 0,
              (metadata.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR),
              metadata.st_uid == getuid() else {
            throw SaveError.unsafePath
        }
    }
}
