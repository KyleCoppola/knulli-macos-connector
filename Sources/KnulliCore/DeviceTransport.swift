import Foundation

public protocol DeviceTransport: Sendable {
    var terminalCommand: String { get }
    func list(path: String) async throws -> [FileEntry]
    func mkdir(path: String) async throws
    func remove(path: String, directory: Bool) async throws
    func push(
        local: URL,
        remote: String,
        onProgress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> (files: Int, bytes: Int64)
    func pull(
        remote: String,
        local: URL,
        onProgress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> (files: Int, bytes: Int64)
    func remoteByteSize(path: String, directory: Bool) async -> Int64?
    func diskUsage(path: String) async throws -> DiskUsage?
    func readTextFile(path: String) async throws -> String
    func probe() async throws -> DeviceInfo
    func copyRemote(from source: String, to destination: String) async throws
    func moveRemote(from source: String, to destination: String) async throws
    func writeTextFile(path: String, contents: String) async throws
    func checksums(path: String) async throws -> [String: String]
    func listFilesRecursive(path: String) async throws -> [SyncFileMeta]
    func captureStorageProbe() async throws -> String
    func interfaceAddresses() async -> [InterfaceAddress]
    func shell(_ command: String, timeout: TimeInterval?) async throws -> ProcessResult
}

extension DeviceTransport {
    /// Legacy adbd may return zero even when the remote shell failed. Require its final acknowledgement.
    public func checkedShell(_ command: String, timeout: TimeInterval) async throws -> String {
        let marker = "KNUL_OK_" + UUID().uuidString
        let wrapped = "(\n\(command)\n)\nstatus=$?\n[ \"$status\" = 0 ] && printf '\\n%s\\n' '\(marker)'"
        let result = try await shell(wrapped, timeout: timeout)
        let text = result.stdout.replacingOccurrences(of: "\r\n", with: "\n")
        let suffix = "\n" + marker + "\n"
        guard result.succeeded, text.hasSuffix(suffix) else {
            let error = result.stderr.isEmpty ? String(result.stdout.suffix(256)) : result.stderr
            throw ConnectorError.adbFailed(error.isEmpty ? "The handheld did not confirm the operation." : error)
        }
        return String(text.dropLast(suffix.count))
    }

    public func checkedInventory(path: String) async throws -> [SyncFileMeta] {
        let root = RemotePath.normalize(path)
        let quoted = RemotePath.quoteForShell(root)
        let output = try await checkedShell("""
        test -d \(quoted) && test ! -L \(quoted) && find \(quoted) -type f -exec stat -c '%Y %s %n' {} +
        """, timeout: 240)
        // Never interpret diagnostics, truncated lines or out-of-tree records as missing files.
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", maxSplits: 2)
            guard parts.count == 3, let epoch = Double(parts[0]), epoch.isFinite, abs(epoch) < 1e12,
                  let size = Int64(parts[1]), size >= 0, parts[2].hasPrefix(root + "/"),
                  RemotePath.normalize(String(parts[2])) == parts[2] else {
                throw ConnectorError.adbFailed("Incomplete file listing at \(root). Sync stopped.")
            }
        }
        return AdbParser.parseRecursiveStat(output, root: root)
    }

    public func verifyHandheld() async throws {
        _ = try await checkedShell("""
        test -d /userdata && (test -s /usr/share/batocera/batocera.version || test -s /usr/share/knulli/knulli.version)
        """, timeout: 8)
    }

    public func remoteByteSize(path: String) async -> Int64? {
        await remoteByteSize(path: path, directory: false)
    }

    public func push(local: URL, remote: String) async throws -> (files: Int, bytes: Int64) {
        try await push(local: local, remote: remote, onProgress: nil)
    }

    public func pull(remote: String, local: URL) async throws -> (files: Int, bytes: Int64) {
        try await pull(remote: remote, local: local, onProgress: nil)
    }
}

extension AdbClient: DeviceTransport {
    public var terminalCommand: String {
        var parts = [adbURL.path]
        if let serial {
            parts.append("-s")
            parts.append(serial)
        }
        parts.append("shell")
        return parts.map(RemotePath.quoteForShell).joined(separator: " ")
    }
}
