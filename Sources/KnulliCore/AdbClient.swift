import Foundation

public struct AdbClient: Sendable {
    public let adbURL: URL
    public let serial: String?
    private let runner: ProcessRunning
    private let listTimeout: TimeInterval
    private let commandTimeout: TimeInterval

    public init(
        adbURL: URL,
        serial: String? = nil,
        runner: ProcessRunning = FoundationProcessRunner(),
        listTimeout: TimeInterval = 15,
        commandTimeout: TimeInterval = 20
    ) {
        self.adbURL = adbURL
        self.serial = serial
        self.runner = runner
        self.listTimeout = listTimeout
        self.commandTimeout = commandTimeout
    }

    public func targeting(serial: String) -> AdbClient {
        AdbClient(
            adbURL: adbURL,
            serial: serial,
            runner: runner,
            listTimeout: listTimeout,
            commandTimeout: commandTimeout
        )
    }

    public func untargeted() -> AdbClient {
        AdbClient(
            adbURL: adbURL,
            serial: nil,
            runner: runner,
            listTimeout: listTimeout,
            commandTimeout: commandTimeout
        )
    }

    public func startServer() async throws {
        let result = try await adb(["start-server"], timeout: commandTimeout, ignoreSerial: true)
        guard result.succeeded else { throw ConnectorError.adbFailed(cleanError(result.combinedOutput)) }
    }

    public func killServer() async throws {
        _ = try await adb(["kill-server"], timeout: commandTimeout, ignoreSerial: true)
    }

    public func reconnect() async throws {
        _ = try await adb(["reconnect"], timeout: 8)
    }

    public func enableTcp(port: Int = 5555) async throws {
        let result = try await adb(["tcpip", "\(port)"], timeout: commandTimeout)
        if !result.succeeded {
            throw ConnectorError.adbFailed(cleanError(result.combinedOutput))
        }
    }

    public func connect(host: String) async throws {
        let result = try await adb(["connect", host], timeout: 8, ignoreSerial: true)
        let output = result.combinedOutput.lowercased()
        if !result.succeeded || output.contains("failed") || output.contains("unable") {
            throw ConnectorError.adbFailed(cleanError(result.combinedOutput))
        }
    }

    public func disconnect(host: String? = nil) async throws {
        var args = ["disconnect"]
        if let host { args.append(host) }
        _ = try await adb(args, timeout: 8, ignoreSerial: true)
    }

    public func version() async throws -> String {
        let result = try await adb(["version"], timeout: commandTimeout)
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func devices() async throws -> [AdbDevice] {
        let result = try await adb(["devices", "-l"], timeout: listTimeout, ignoreSerial: true)
        guard result.succeeded else { throw ConnectorError.adbFailed(cleanError(result.combinedOutput)) }
        return AdbParser.parseDevices(result.stdout)
    }

    public func waitForDevice(timeout: TimeInterval = 8) async throws -> AdbDevice {
        let result = try await adb(["wait-for-device"], timeout: timeout)
        if !result.succeeded {
            throw ConnectorError.adbFailed(result.combinedOutput)
        }
        let found = try await devices()
        guard let ready = found.first(where: \.isReady) ?? found.first else {
            throw ConnectorError.noDevice
        }
        if !ready.isReady {
            throw ConnectorError.deviceNotReady(ready.state)
        }
        return ready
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

        let lsCommand = "ls -la --color=never -- \(quoted)"
        let result = try await shell(lsCommand, timeout: 45)
        if !result.succeeded {
            let fallback = try await shell("ls -la \(quoted)", timeout: 45)
            if !fallback.succeeded {
                throw ConnectorError.adbFailed(cleanError(fallback.combinedOutput))
            }
            return AdbParser.parseLs(fallback.combinedOutput, parentPath: path)
        }
        let listed = AdbParser.parseLs(result.combinedOutput, parentPath: path)
        if listed.isEmpty, result.combinedOutput.contains("|") {
            return AdbParser.parseFindStat(result.combinedOutput, parentPath: path)
        }
        return listed
    }

    public func push(
        local: URL,
        remote: String,
        onProgress: (@Sendable (TransferProgress) -> Void)? = nil
    ) async throws -> (files: Int, bytes: Int64) {
        let destination = RemotePath.normalize(remote)
        let result = try await adb(
            ["push", local.path, destination],
            timeout: nil,
            onOutput: progressHandler(onProgress)
        )
        if !result.succeeded {
            throw ConnectorError.adbFailed(cleanError(result.combinedOutput))
        }
        return AdbParser.parsePushSummary(result.combinedOutput) ?? (1, 0)
    }

    public func pull(
        remote: String,
        local: URL,
        onProgress: (@Sendable (TransferProgress) -> Void)? = nil
    ) async throws -> (files: Int, bytes: Int64) {
        let source = RemotePath.normalize(remote)
        let result = try await adb(
            ["pull", source, local.path],
            timeout: nil,
            onOutput: progressHandler(onProgress)
        )
        if !result.succeeded {
            throw ConnectorError.adbFailed(cleanError(result.combinedOutput))
        }
        return AdbParser.parsePushSummary(result.combinedOutput) ?? (1, 0)
    }

    public func remoteByteSize(path: String, directory: Bool = false) async -> Int64? {
        let quoted = RemotePath.quoteForShell(RemotePath.normalize(path))
        if !directory,
           let result = try? await shell("stat -c %s \(quoted)", timeout: 3),
           result.succeeded,
           let value = Int64(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)),
           value >= 0
        {
            return value
        }
        if let result = try? await shell("du -sk \(quoted)", timeout: 4), result.succeeded {
            let token = result.stdout.split(whereSeparator: \.isWhitespace).first.map(String.init)
            if let token, let kilobytes = Int64(token), kilobytes >= 0, kilobytes <= Int64.max / 1024 {
                return kilobytes * 1024
            }
        }
        return nil
    }

    public func diskUsage(path: String = KnulliPaths.userdata) async throws -> DiskUsage? {
        let quoted = RemotePath.quoteForShell(path)
        let result = try await shell("df -k \(quoted)", timeout: commandTimeout)
        if !result.succeeded {
            return nil
        }
        return AdbParser.parseDf(result.stdout, mountPoint: path)
    }

    public func readTextFile(path: String) async throws -> String {
        let quoted = RemotePath.quoteForShell(path)
        let result = try await shell("cat \(quoted)", timeout: commandTimeout)
        if !result.succeeded {
            throw ConnectorError.adbFailed(cleanError(result.combinedOutput))
        }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func probe() async throws -> DeviceInfo {
        let serial = try await currentSerial()
        async let board = optionalText([
            "/boot/boot/batocera.board",
            "/usr/share/batocera/batocera.board",
        ])
        async let version = optionalText([
            "/usr/share/batocera/batocera.version",
            "/usr/share/knulli/knulli.version",
        ])
        async let hostname = optionalShell("hostname")
        let boardValue = await board
        let versionValue = await version
        let hostnameValue = await hostname
        let disk = try? await diskUsage()
        return DeviceInfo(
            serial: serial,
            board: boardValue,
            version: versionValue,
            hostname: hostnameValue,
            disk: disk
        )
    }

    public func writeTextFile(path: String, contents: String) async throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try contents.data(using: .utf8)?.write(to: temp)
        defer { try? FileManager.default.removeItem(at: temp) }
        _ = try await push(local: temp, remote: RemotePath.normalize(path))
    }

    public func checksums(path: String) async throws -> [String: String] {
        let quoted = RemotePath.quoteForShell(RemotePath.normalize(path))
        let command = "find \(quoted) -type f -exec md5sum {} +"
        if let result = try? await shell(command, timeout: 300) {
            return AdbParser.parseChecksums(result.combinedOutput, root: path)
        }
        return [:]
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
        let commands = [
            "ip -4 -o addr show",
            "hostname -I",
            "ifconfig",
        ]
        for command in commands {
            guard let result = try? await shell(command, timeout: 6), result.succeeded else { continue }
            let found = AdbParser.parseInterfaceAddresses(result.stdout)
            if !found.isEmpty { return found }
        }
        return []
    }

    public func ipv4Addresses() async -> [String] {
        await interfaceAddresses().map(\.address)
    }

    public func shell(_ command: String, timeout: TimeInterval?) async throws -> ProcessResult {
        try await adb(["shell", command], timeout: timeout)
    }

    private func currentSerial() async throws -> String {
        if let serial { return serial }
        let devices = try await devices()
        guard let ready = devices.first(where: \.isReady) else {
            if let first = devices.first {
                throw ConnectorError.deviceNotReady(first.state)
            }
            throw ConnectorError.noDevice
        }
        return ready.serial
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
        guard let result = try? await shell(command, timeout: commandTimeout), result.succeeded else {
            return nil
        }
        let value = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func adb(
        _ arguments: [String],
        timeout: TimeInterval?,
        onOutput: (@Sendable (String) -> Void)? = nil,
        ignoreSerial: Bool = false
    ) async throws -> ProcessResult {
        var args = arguments
        if let serial, !ignoreSerial {
            args = ["-s", serial] + args
        }
        do {
            return try await runner.run(
                executable: adbURL,
                arguments: args,
                timeout: timeout,
                onOutput: onOutput
            )
        } catch let error as ConnectorError {
            throw error
        } catch {
            throw ConnectorError.adbFailed(error.localizedDescription)
        }
    }

    private func progressHandler(
        _ onProgress: (@Sendable (TransferProgress) -> Void)?
    ) -> (@Sendable (String) -> Void)? {
        guard let onProgress else { return nil }
        return { chunk in
            for progress in AdbParser.parseProgressChunk(chunk) {
                onProgress(progress)
            }
        }
    }

    private func cleanError(_ output: String) -> String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "ADB command failed."
        }
        return trimmed
    }
}
