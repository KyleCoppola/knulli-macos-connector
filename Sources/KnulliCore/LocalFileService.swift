import CryptoKit
import Foundation

public struct LocalFileService: @unchecked Sendable {
    private let fileManager: FileManager

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    public func homeDirectory() -> URL {
        fileManager.homeDirectoryForCurrentUser
    }

    public func downloadsDirectory() -> URL {
        fileManager.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? homeDirectory().appendingPathComponent("Downloads")
    }

    public func list(path: URL) throws -> [FileEntry] {
        let contents = try fileManager.contentsOfDirectory(
            at: path,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        var entries: [FileEntry] = []
        for url in contents {
            let values = try url.resourceValues(forKeys: [
                .isDirectoryKey,
                .fileSizeKey,
                .contentModificationDateKey,
                .isSymbolicLinkKey,
            ])
            let isDirectory = values.isDirectory ?? false
            entries.append(
                FileEntry(
                    name: url.lastPathComponent,
                    path: url.path,
                    isDirectory: isDirectory,
                    isSymlink: values.isSymbolicLink ?? false,
                    size: Int64(values.fileSize ?? 0),
                    modified: values.contentModificationDate
                )
            )
        }
        return entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public func fileSize(at url: URL) -> Int64 {
        inventory(at: url).bytes
    }

    public func inventory(at url: URL) -> (count: Int, bytes: Int64, sizes: [String: Int64]) {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return (0, 0, [:])
        }
        if !isDirectory.boolValue {
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            return (1, size, [url.path: size, url.lastPathComponent: size])
        }
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return (0, 0, [:])
        }
        var total: Int64 = 0
        var count = 0
        var sizes: [String: Int64] = [:]
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            if values?.isDirectory == true { continue }
            let size = Int64(values?.fileSize ?? 0)
            total += size
            count += 1
            sizes[fileURL.path] = size
            sizes[fileURL.lastPathComponent] = size
        }
        return (count, total, sizes)
    }

    public func directorySize(at url: URL) -> Int64 {
        inventory(at: url).bytes
    }

    public func mkdir(at url: URL) throws {
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
    }

    public func trash(at url: URL) throws {
        try fileManager.trashItem(at: url, resultingItemURL: nil)
    }

    private func validateDestination(_ destination: URL, source: URL) throws {
        let src = source.resolvingSymlinksInPath().standardizedFileURL.path
        let dest = destination.resolvingSymlinksInPath().standardizedFileURL.path
        guard src != dest, !dest.hasPrefix(src + "/"), !fileManager.fileExists(atPath: destination.path) else {
            throw CocoaError(.fileWriteFileExists)
        }
    }

    public func copyItem(from source: URL, to destination: URL) throws {
        try validateDestination(destination, source: source)
        try fileManager.copyItem(at: source, to: destination)
    }

    public func moveItem(from source: URL, to destination: URL) throws {
        try validateDestination(destination, source: source)
        try fileManager.moveItem(at: source, to: destination)
    }

    public func rename(at url: URL, to name: String) throws {
        guard FileNameRules.problem(with: name) == nil else { throw ConnectorError.invalidPath(name) }
        let destination = url.deletingLastPathComponent().appendingPathComponent(name)
        if destination.standardizedFileURL.path == url.standardizedFileURL.path {
            return
        }
        if fileManager.fileExists(atPath: destination.path) {
            throw CocoaError(.fileWriteFileExists)
        }
        try fileManager.moveItem(at: url, to: destination)
    }

    public func modificationDate(at url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    public func setModificationDate(_ date: Date, at url: URL) {
        try? fileManager.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    public func md5(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = Insecure.MD5()
        while true {
            let chunk = handle.readData(ofLength: 1024 * 1024)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public func syncInventory(at root: URL) throws -> [SyncFileMeta] {
        var failure: Error?
        guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw ConnectorError.invalidPath(root.path)
        }
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles],
            errorHandler: { _, error in failure = error; return false }
        ) else {
            throw ConnectorError.invalidPath(root.path)
        }
        var items: [SyncFileMeta] = []
        let rootPath = root.standardizedFileURL.path
        let container = root.standardizedFileURL.lastPathComponent
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey,
                .isDirectoryKey,
                .fileSizeKey,
                .contentModificationDateKey,
            ])
            if values.isDirectory == true { continue }
            guard values.isRegularFile == true, values.isSymbolicLink == false,
                  let size = values.fileSize, let modified = values.contentModificationDate else {
                throw ConnectorError.invalidPath(fileURL.path)
            }
            let full = fileURL.standardizedFileURL.path
            var relative = fileURL.lastPathComponent
            if full.hasPrefix(rootPath + "/") {
                relative = String(full.dropFirst(rootPath.count + 1))
            }
            if SyncPlanner.shouldIgnore(relative) { continue }
            if RemotePath.echoesContainer(relative, containerName: container) { continue }
            items.append(
                SyncFileMeta(
                    relativePath: relative,
                    size: Int64(size),
                    modified: modified
                )
            )
        }
        if let failure { throw failure }
        return items
    }
}
