import Foundation

extension DeviceTransport {
    public func mkdir(path: String) async throws {
        let guardPath = try PathSafety.noLinks(path)
        _ = try await checkedShell("""
        \(guardPath)
        mkdir -- \(RemotePath.quoteForShell(path))
        """, timeout: 20)
    }

    public func remove(path: String, directory: Bool) async throws {
        try PathSafety.validateDelete(path)
        let guardPath = try PathSafety.noLinks(path)
        let quoted = RemotePath.quoteForShell(path)
        let command = directory ? "test -d \(quoted) && rm -r -- \(quoted)" : "test -f \(quoted) && rm -- \(quoted)"
        _ = try await checkedShell("\(guardPath)\n\(command)", timeout: 60)
    }

    public func copyRemote(from source: String, to destination: String) async throws {
        try await relocate(source, destination, moving: false)
    }

    public func moveRemote(from source: String, to destination: String) async throws {
        try PathSafety.validateDelete(source)
        try await relocate(source, destination, moving: true)
    }

    private func relocate(_ source: String, _ destination: String, moving: Bool) async throws {
        guard source != destination, !destination.hasPrefix(source + "/") else {
            throw ConnectorError.invalidPath(destination)
        }
        let src = RemotePath.quoteForShell(source)
        let dst = RemotePath.quoteForShell(destination)
        _ = try await checkedShell("""
        \(try PathSafety.noLinks(source))
        \(try PathSafety.noLinks(destination))
        test ! -e \(dst) || { echo 'Destination already exists.'; exit 1; }
        \(moving ? "mv" : "cp -a") -- \(src) \(dst)
        """, timeout: 900)
    }

    /// Verify the exact inventory snapshot again before publishing an upload.
    static func destinationCheck(_ path: String, replacing expected: SyncFileMeta?) throws -> String {
        let quoted = RemotePath.quoteForShell(path)
        let check: String
        if let expected {
            guard let stamp = Int64(exactly: expected.modified.timeIntervalSince1970.rounded(.towardZero)) else {
                throw ConnectorError.invalidPath(path)
            }
            check = """
            test -f \(quoted) && test "$(stat -c '%Y %s' \(quoted))" = '\(stamp) \(expected.size)' || { echo 'The device file changed. Sync again.'; exit 1; }
            """
        } else {
            check = "test ! -e \(quoted) || { echo 'Destination already exists.'; exit 1; }"
        }
        return try PathSafety.noLinks(path) + "\n" + check
    }

    public func checkDestination(_ path: String, replacing expected: SyncFileMeta? = nil) async throws {
        _ = try await checkedShell(Self.destinationCheck(path, replacing: expected), timeout: 12)
    }

    /// A cancelled transfer leaves only a hidden, uniquely named partial on the card.
    /// The destination is unchanged until the upload is complete.
    public func upload(
        local: URL, to destination: String, replacing expected: SyncFileMeta? = nil,
        onProgress: (@Sendable (TransferProgress) -> Void)? = nil
    ) async throws -> (files: Int, bytes: Int64) {
        let parent = RemotePath.parent(of: destination)
        let temp = RemotePath.join(parent, ".knulli-partial-" + UUID().uuidString)
        let qTemp = RemotePath.quoteForShell(temp)
        let check = try Self.destinationCheck(destination, replacing: expected)
        let values = try local.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isSymbolicLink == false, values.isRegularFile == true || (expected == nil && values.isDirectory == true) else {
            throw ConnectorError.invalidPath(local.path)
        }
        _ = try await checkedShell("""
        \(check)
        test ! -e \(qTemp) && test ! -L \(qTemp) && mkdir -p \(RemotePath.quoteForShell(parent))
        """, timeout: 20)
        let summary = try await push(local: local, remote: temp, onProgress: onProgress)
        guard !WorkCancel.shared.shouldStop else { throw ConnectorError.cancelled }
        let verify = values.isDirectory == true
            ? "test -d \(qTemp)"
            : "test -f \(qTemp) && test \"$(stat -c %s \(qTemp))\" = '\(values.fileSize ?? -1)'"
        _ = try await checkedShell("""
        \(check)
        test ! -L \(qTemp) && \(verify) && mv -- \(qTemp) \(RemotePath.quoteForShell(destination))
        """, timeout: 30)
        return summary
    }
}
