import Foundation

public struct FolderAccessError: LocalizedError, Equatable, Sendable {
    public init() {}

    public var errorDescription: String? { MacFolderAccess.deniedMessage }
}

public enum MacFolderAccess {
    public static let deniedMessage = "Unofficial Knulli Connector needs folder access to save files here. In System Settings, open Privacy & Security, then Files and Folders, and turn on folder access for Unofficial Knulli Connector."

    public static let settingsURLs = [
        URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_FilesAndFolders")!,
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!,
    ]

    public static func isDenied(_ text: String) -> Bool {
        let lowered = text.lowercased()
        if lowered.contains("not found") || lowered.contains("no such file") { return false }
        return lowered.contains("operation not permitted")
            || lowered.contains("permission denied")
            || lowered.contains("not permitted")
    }

    public static func isDenied(_ error: Error) -> Bool {
        if error is FolderAccessError { return true }
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain && ns.code == Int(EPERM) { return true }
        if ns.domain == NSCocoaErrorDomain && (ns.code == NSFileWriteNoPermissionError || ns.code == NSFileReadNoPermissionError) {
            return true
        }
        if isDenied(ns.localizedDescription) { return true }
        if let description = (error as? LocalizedError)?.errorDescription, isDenied(description) { return true }
        return false
    }

    public static func prepare(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let probe = folder.appendingPathComponent(".knulli-folder-access-\(UUID().uuidString)")
        do {
            try Data("ok".utf8).write(to: probe, options: .atomic)
            try? FileManager.default.removeItem(at: probe)
        } catch {
            try? FileManager.default.removeItem(at: probe)
            if isDenied(error) { throw FolderAccessError() }
            throw error
        }
    }

    public static func stagingFile(named name: String) throws -> URL {
        guard FileNameRules.problem(with: name) == nil else { throw ConnectorError.invalidPath(name) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("knulli-stage", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(name)
    }

    public static func discard(_ staged: URL) {
        let parent = staged.deletingLastPathComponent()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("knulli-stage", isDirectory: true)
        guard UUID(uuidString: parent.lastPathComponent) != nil,
              parent.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path else { return }
        try? FileManager.default.removeItem(at: parent)
    }

    /// Never follow links under a selected backup directory, including broken links.
    public static func child(_ relative: String, under root: URL) throws -> URL {
        var url = root
        for component in relative.split(separator: "/", omittingEmptySubsequences: false) {
            let name = String(component)
            guard FileNameRules.problem(with: name) == nil else { throw ConnectorError.invalidPath(relative) }
            url.appendPathComponent(name)
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil {
                throw ConnectorError.invalidPath(url.path)
            }
        }
        return url
    }

    public static func install(staged: URL, at destination: URL, replacing expected: SyncFileMeta? = nil) throws {
        do {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if FileManager.default.fileExists(atPath: destination.path) {
                guard let expected else { throw CocoaError(.fileWriteFileExists) }
                try verify(destination, matches: expected)
                let values = try staged.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink == false else {
                    throw ConnectorError.invalidPath(staged.path)
                }
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: staged)
            } else {
                try FileManager.default.moveItem(at: staged, to: destination)
            }
        } catch {
            if isDenied(error) { throw FolderAccessError() }
            throw error
        }
    }

    public static func verify(_ url: URL, matches expected: SyncFileMeta) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false,
              let size = values.fileSize, Int64(size) == expected.size, values.contentModificationDate == expected.modified else {
            throw ConnectorError.adbFailed("The Mac file changed during sync. Try again.")
        }
    }

    public static func copyForReading(_ source: URL) throws -> URL {
        let staged = try stagingFile(named: source.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: source, to: staged)
            // scp -r follows links. Check the private snapshot, including hidden children.
            if try staged.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                var failure: Error?
                guard let tree = FileManager.default.enumerator(at: staged, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                                               errorHandler: { _, error in failure = error; return false }) else {
                    throw ConnectorError.invalidPath(source.path)
                }
                for case let child as URL in tree {
                    guard try child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                        throw ConnectorError.invalidPath(source.path)
                    }
                }
                if let failure { throw failure }
            }
            return staged
        } catch {
            discard(staged)
            if isDenied(error) { throw FolderAccessError() }
            throw error
        }
    }
}
