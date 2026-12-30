import Foundation

public struct SshClient: DeviceTransport, Sendable {
    public let host: String
    private let runner: ProcessRunning
    private let identity: URL
    private let knownHosts: URL
    private let sshURL = URL(fileURLWithPath: "/usr/bin/ssh")
    private let scpURL = URL(fileURLWithPath: "/usr/bin/scp")

    public init(
        host: String,
        runner: ProcessRunning = FoundationProcessRunner(),
        fileManager: FileManager = .default,
        pinnedHosts: URL? = nil,
        identity: URL? = nil
    ) throws {
        guard DeviceAgent.isIPv4(host) else { throw ConnectorError.invalidPath(host) }
        self.host = host
        self.runner = runner
        self.identity = try identity ?? SshIdentity.privateKeyURL(fileManager: fileManager)
        self.knownHosts = try pinnedHosts ?? SshIdentity.knownHostsURL(fileManager: fileManager)
    }

    public var terminalCommand: String {
        (["/usr/bin/ssh"] + Self.keyArguments(identity: identity, knownHosts: knownHosts, host: host, command: nil))
            .map(RemotePath.quoteForShell).joined(separator: " ")
    }

    public static func keyArguments(identity: URL, knownHosts: URL, host: String, command: String?) -> [String] {
        var args = sharedOptions(identity: identity, knownHosts: knownHosts)
        args += ["-o", "BatchMode=yes", "-o", "PreferredAuthentications=publickey", "root@\(host)"]
        if let command {
            args.append(command)
        }
        return args
    }

    /// A sleeping Wi-Fi radio can outlast the first SSH handshake. Only replay
    /// this fixed, read-only probe. Never retry arbitrary shell commands or SCP.
    public func verifyConnection() async throws {
        try Task.checkCancellation()
        do {
            try await verifyHandheld()
            return
        } catch let error as ConnectorError {
            switch error {
            case .timeout:
                break
            case let .adbFailed(message) where message.lowercased().contains("timed out"):
                break
            default:
                throw error
            }
        }
        try await Task.sleep(for: .milliseconds(350))
        guard !WorkCancel.shared.shouldStop else { throw ConnectorError.cancelled }
        try Task.checkCancellation()
        try await verifyHandheld()
    }

    public func canUseKey() async -> Bool {
        do {
            try await verifyConnection()
            return true
        } catch {
            return false
        }
    }

    public func list(path: String) async throws -> [FileEntry] {
        let quoted = RemotePath.quoteForShell(RemotePath.normalize(path))
        let findCommand = "find \(quoted) -mindepth 1 -maxdepth 1 -exec stat -c '%F|%s|%Y|%n' {} +"
        if let probed = try? await shell(findCommand, timeout: 45), probed.succeeded {
            let entries = AdbParser.parseFindStat(probed.combinedOutput, parentPath: path)
            if !entries.isEmpty {
                return entries
            }
        }
        let result = try await shell("ls -la --color=never -- \(quoted)", timeout: 45)
        if !result.succeeded {
            throw ConnectorError.adbFailed(clean(result.combinedOutput))
        }
        return AdbParser.parseLs(result.combinedOutput, parentPath: path)
    }

    public func push(
        local: URL,
        remote: String,
        onProgress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> (files: Int, bytes: Int64) {
        let destination = RemotePath.normalize(remote)
        var isDirectory: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: local.path, isDirectory: &isDirectory)
        onProgress?(TransferProgress(percent: 0, fileName: local.lastPathComponent))
        try await copy(local.path, toRemote: destination, recursive: isDirectory.boolValue)
        let bytes = Int64((try? local.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        onProgress?(TransferProgress(percent: 100, fileName: local.lastPathComponent, bytes: bytes))
        return (1, bytes)
    }

    public func pull(
        remote: String,
        local: URL,
        onProgress: (@Sendable (TransferProgress) -> Void)?
    ) async throws -> (files: Int, bytes: Int64) {
        let source = RemotePath.normalize(remote)
        guard source.rangeOfCharacter(from: CharacterSet(charactersIn: "*?[]\\{}")) == nil else {
            throw ConnectorError.adbFailed("This name contains a wildcard. Use USB for this file.")
        }
        let quoted = RemotePath.quoteForShell(source)
        let directory = (try? await shell("test -d \(quoted)", timeout: 8))?.succeeded == true
        onProgress?(TransferProgress(percent: 0, fileName: local.lastPathComponent))
        try await copy(remote: source, toLocal: local.path, recursive: directory)
        let bytes = Int64((try? local.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        onProgress?(TransferProgress(percent: 100, fileName: local.lastPathComponent, bytes: bytes))
        return (1, bytes)
    }

    public func remoteByteSize(path: String, directory: Bool = false) async -> Int64? {
        let quoted = RemotePath.quoteForShell(RemotePath.normalize(path))
        if !directory,
           let result = try? await shell("stat -c %s \(quoted)", timeout: 4),
           result.succeeded,
           let value = Int64(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
        {
            return value
        }
        return nil
    }

    public func diskUsage(path: String) async throws -> DiskUsage? {
        let quoted = RemotePath.quoteForShell(path)
        let result = try await shell("df -k \(quoted)", timeout: 20)
        guard result.succeeded else { return nil }
        return AdbParser.parseDf(result.stdout, mountPoint: path)
    }

    public func readTextFile(path: String) async throws -> String {
        let quoted = RemotePath.quoteForShell(path)
        let result = try await shell("cat \(quoted)", timeout: 20)
        if !result.succeeded {
            throw ConnectorError.adbFailed(clean(result.combinedOutput))
        }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func probe() async throws -> DeviceInfo {
        async let board = optionalText([
            "/boot/boot/batocera.board",
            "/usr/share/batocera/batocera.board",
        ])
        async let version = optionalText([
            "/usr/share/batocera/batocera.version",
            "/usr/share/knulli/knulli.version",
        ])
        async let hostname = optionalShell("hostname")
        return DeviceInfo(
            serial: "ssh:\(host)",
            board: await board,
            version: await version,
            hostname: await hostname,
            disk: try? await diskUsage(path: KnulliPaths.userdata)
        )
    }

    public func writeTextFile(path: String, contents: String) async throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard let data = contents.data(using: .utf8) else { return }
        try data.write(to: temp)
        defer { try? FileManager.default.removeItem(at: temp) }
        _ = try await push(local: temp, remote: path, onProgress: nil)
    }

    public func checksums(path: String) async throws -> [String: String] {
        let quoted = RemotePath.quoteForShell(RemotePath.normalize(path))
        let result = try await shell("find \(quoted) -type f -exec md5sum {} +", timeout: 300)
        guard result.succeeded else { return [:] }
        return AdbParser.parseChecksums(result.combinedOutput, root: path)
    }

    public func listFilesRecursive(path: String) async throws -> [SyncFileMeta] {
        try await checkedInventory(path: path)
    }

    public func captureStorageProbe() async throws -> String {
        let output = try await checkedShell(StorageResolver.probeScript, timeout: 25)
        guard output.contains("===CANDIDATES==="), !StorageResolver.parseProbe(output).candidates.isEmpty else {
            throw ConnectorError.adbFailed("Cannot verify the KNULLI storage layout. Reconnect the handheld.")
        }
        return output
    }

    public func interfaceAddresses() async -> [InterfaceAddress] {
        guard let result = try? await shell("ip -4 -o addr show", timeout: 6), result.succeeded else { return [] }
        return AdbParser.parseInterfaceAddresses(result.stdout)
    }

    public func shell(_ command: String, timeout: TimeInterval?) async throws -> ProcessResult {
        try await runner.run(
            executable: sshURL,
            arguments: Self.keyArguments(identity: identity, knownHosts: knownHosts, host: host, command: command),
            timeout: timeout,
            onOutput: nil
        )
    }

    private func copy(_ localPath: String, toRemote remotePath: String, recursive: Bool) async throws {
        var arguments = Self.transferOptions(identity: identity, knownHosts: knownHosts)
        arguments.append("-p")
        if recursive { arguments.append("-r") }
        arguments.append(localPath)
        arguments.append("root@\(host):\(remotePath)")
        let result = try await runner.run(executable: scpURL, arguments: arguments, timeout: nil, onOutput: nil)
        if !result.succeeded {
            throw ConnectorError.adbFailed(clean(result.combinedOutput))
        }
    }

    private func copy(remote remotePath: String, toLocal localPath: String, recursive: Bool) async throws {
        var arguments = Self.transferOptions(identity: identity, knownHosts: knownHosts)
        arguments.append("-p")
        if recursive { arguments.append("-r") }
        arguments.append("root@\(host):\(remotePath)")
        arguments.append(localPath)
        let result = try await runner.run(executable: scpURL, arguments: arguments, timeout: nil, onOutput: nil)
        if !result.succeeded {
            throw ConnectorError.adbFailed(clean(result.combinedOutput))
        }
    }

    private func optionalText(_ paths: [String]) async -> String? {
        for path in paths {
            if let value = try? await readTextFile(path: path), !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private func optionalShell(_ command: String) async -> String? {
        guard let result = try? await shell(command, timeout: 8), result.succeeded else { return nil }
        let value = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func clean(_ output: String) -> String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "SSH command failed." : trimmed
    }

    private static func sharedOptions(identity: URL, knownHosts: URL) -> [String] {
        [
            "-F", "/dev/null", "-i", identity.path,
            "-o", "HostKeyAlias=knulli-usb-paired",
            "-o", "GlobalKnownHostsFile=/dev/null",
            "-o", "UpdateHostKeys=no",
            "-o", "IdentityAgent=none",
            "-o", "ServerAliveInterval=10",
            "-o", "ServerAliveCountMax=3",
            "-o", "IdentitiesOnly=yes",
            "-o", "StrictHostKeyChecking=yes",
            "-o", "UserKnownHostsFile=\"\(knownHosts.path.replacingOccurrences(of: "%", with: "%%"))\"",
            "-o", "ConnectTimeout=5",
        ]
    }

    private static func transferOptions(identity: URL, knownHosts: URL) -> [String] {
        sharedOptions(identity: identity, knownHosts: knownHosts) + ["-o", "BatchMode=yes"]
    }
}
