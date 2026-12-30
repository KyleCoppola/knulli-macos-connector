import Foundation
import KnulliCore

private func scratchDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    return url
}

func testNoClobberOrSelfPaste() throws {
    let root = try scratchDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("a")
    let dest = root.appendingPathComponent("b")
    try Data("source".utf8).write(to: source)
    try Data("keep".utf8).write(to: dest)
    let files = LocalFileService()
    for target in [source, dest] {
        try expectThrows(CocoaError.self) { try files.copyItem(from: source, to: target) }
        try expectThrows(CocoaError.self) { try files.moveItem(from: source, to: target) }
    }
    try expectThrows(CocoaError.self) { try files.copyItem(from: root, to: root.appendingPathComponent("nested")) }
    try expectThrows(CocoaError.self) { try MacFolderAccess.install(staged: source, at: dest) }
    try expectEqual(try Data(contentsOf: source), Data("source".utf8))
    try expectEqual(try Data(contentsOf: dest), Data("keep".utf8))
}

func testSavedSnapshotReplacement() throws {
    let root = try scratchDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let destination = root.appendingPathComponent("game.srm")
    let local = LocalFileService()
    try Data("original".utf8).write(to: destination)
    let snapshot = try local.syncInventory(at: root)[0]
    let staged = try MacFolderAccess.stagingFile(named: "game.srm")
    defer { MacFolderAccess.discard(staged) }
    try Data("new".utf8).write(to: staged)
    try Data("edited while copying".utf8).write(to: destination)
    try expectThrows(ConnectorError.self) {
        try MacFolderAccess.install(staged: staged, at: destination, replacing: snapshot)
    }
    try expectEqual(try Data(contentsOf: destination), Data("edited while copying".utf8))
    let fresh = try local.syncInventory(at: root)[0]
    try MacFolderAccess.install(staged: staged, at: destination, replacing: fresh)
    try expectEqual(try Data(contentsOf: destination), Data("new".utf8))
}

func testNoTraversalOrLinkFollow() throws {
    let root = try scratchDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    for name in ["..", ".", "/", "a/b", "x\ny", "x\0y"] {
        try expectThrows(ConnectorError.self) { _ = try MacFolderAccess.stagingFile(named: name) }
    }
    try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("linked"), withDestinationURL: root)
    for path in ["../s", "/s", "linked/s", "a//s"] {
        try expectThrows(ConnectorError.self) { _ = try MacFolderAccess.child(path, under: root) }
    }
    try expectThrows(ConnectorError.self) { _ = try LocalFileService().syncInventory(at: root) }
    let existing = root.appendingPathComponent(".knulli-folder-access")
    try Data("untouched".utf8).write(to: existing)
    try MacFolderAccess.prepare(root)
    try expectEqual(try Data(contentsOf: existing), Data("untouched".utf8))
}

func testRestrictMutations() throws {
    let layout = StorageLayout(shareRoot: "/media/SD", folderRoots: ["saves": "/mnt/second/save data"])
    for path in ["/", "/etc/passwd", "/boot/boot/batocera", "/media/SD", "/media/SD/../other/file",
                 "/mnt/second/save data", "/mnt/second/other", "/userdata/game", "/media/SD/a\nb"] {
        try expect(!layout.allowsMutation(path), "protected \(path)")
    }
    try expect(layout.allowsMutation("/media/SD/games/test"), "child on share")
    try expect(layout.allowsMutation("/mnt/second/save data/game"), "child on second mount")
    try expectThrows(ConnectorError.self) { try PathSafety.validateDelete("/userdata/system") }
    try expectEqual(AdbParser.parseFindStat("regular file|12|456|/etc/hosts", parentPath: "/userdata").count, 0)
    try expectEqual(AdbParser.parseLs("-rw-r--r-- 1 root root 1 Jan 1 2025 ../escape", parentPath: "/userdata").count, 0)
    try expectEqual(TransferMath.bytes(percent: 100, total: Int64.max), Int64.max)
    try expectEqual(AdbDevice.pickPreferred(from: [AdbDevice(serial: "PHONE", state: .device, model: "Pixel")]), nil)
}

func testProtectedInventory() throws {
    for path in ["system/ssh/dropbear_ed25519_host_key", ".ssh/id_ed25519", "knulli-connector/agent.sh", "folder/.hidden/file"] {
        try expect(SyncPlanner.shouldIgnore(path), path)
    }
    try expect(!RemotePath.echoesContainer("system/saves/game.srm", containerName: "saves"), "nested saves are real files")
    try expect(RemotePath.echoesContainer("saves/system/game.srm", containerName: "saves"), "avoid nested backup root")
    let a = SyncFileMeta(relativePath: "Game", size: 5, modified: Date())
    let b = SyncFileMeta(relativePath: "game", size: 6, modified: Date())
    try expectThrows(ConnectorError.self) { try SyncPlanner.validateInventory([a,b]) }
    try expectEqual(SyncSettings().trigger, .manual)
    try expectEqual(SyncSettings().allowReplacements, false)
    let pair = SyncPair(relativePath: "game", local: a, remote: b)
    try expect(!SyncPlanner.permitsCopy(pair, allowReplacements: true), "ambiguous clocks")
    let newer = SyncFileMeta(relativePath: "game", size: 7, modified: b.modified.addingTimeInterval(60))
    let conflict = SyncPair(relativePath: "game", local: b, remote: newer)
    try expect(!SyncPlanner.permitsCopy(conflict, allowReplacements: false), "explicit consent required")
    try expect(SyncPlanner.permitsCopy(conflict, allowReplacements: true), "newer file with permission")
}

func testPinnedKeyAndShellQuoting() throws {
    let key = "ssh-ed25519 " + Data([0,0,0,11] + Array("ssh-ed25519".utf8) + [0,0,0,32] + Array(repeating: UInt8(1), count: 32)).base64EncodedString()
    try expectEqual(try SshIdentity.publicKey(in: "header\n\(key) comment\nfooter"), key)
    try expectThrows(ConnectorError.self) { _ = try SshIdentity.publicKey(in: key + "\n" + key) }
    try expectThrows(ConnectorError.self) { _ = try SshIdentity.publicKey(in: "ssh-ed25519 AAAA") }
    let script = try SshIdentity.authorizeCommand(publicKey: key + " ignored")
    try expect(!script.contains("sed -i") && !script.contains("custom.sh") && !script.contains("ignored"), "pairing scope")
    let url = URL(fileURLWithPath: "/tmp/Test Support/known Hosts")
    let options = SshClient.keyArguments(identity: url, knownHosts: url, host: "192.0.2.2", command: nil)
    for option in ["StrictHostKeyChecking=yes", "HostKeyAlias=knulli-usb-paired", "BatchMode=yes",
                   "UserKnownHostsFile=\"\(url.path)\"", "PreferredAuthentications=publickey"] {
        try expect(options.contains(option), "SSH option \(option)")
    }
    for bad in ["-bad", "0.0.a.0.1", "1.2..3.4", "192.0.2.1/24", "192.0.2.999"] {
        try expect(!DeviceAgent.isIPv4(bad), "invalid host")
    }
    let shell = AdbClient(adbURL: url, serial: "X'Y").terminalCommand
    try expectEqual(shell, "'/tmp/Test Support/known Hosts' '-s' 'X'\\''Y' 'shell'")
}

private func success(_ command: String, text: String = "") throws -> ProcessResult {
    guard let match = command.range(of: #"KNUL_OK_[A-F0-9-]+"#, options: .regularExpression) else {
        throw Expectation.failed("missing status marker")
    }
    return ProcessResult(exitCode: 0, stdout: text + "\r\n" + command[match] + "\r\n", stderr: "")
}

func testFailedInventoryCannotLookEmpty() async throws {
    for scenario in 0...3 {
        let runner = MockProcessRunner { _, args in
            let record = "1700000000 9 /userdata/saves/test.srm\n"
            switch scenario {
            case 0: return ProcessResult(exitCode: 0, stdout: record, stderr: "")
            case 1: return try success(args.last!, text: record + "stat failed\n")
            case 2: return try success(args.last!, text: "10 1 /etc/file\n")
            default: return try success(args.last!)
            }
        }
        let adb = AdbClient(adbURL: URL(fileURLWithPath: "/tmp/mock"), runner: runner)
        do {
            let result = try await adb.listFilesRecursive(path: "/userdata/saves")
            try expect(scenario == 3 && result.isEmpty, "only a confirmed empty directory is empty")
        } catch is ConnectorError {
            try expect(scenario < 3, "valid empty directory must work")
        }
    }
}

func testInterruptedUpload() async throws {
    let root = try scratchDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let local = root.appendingPathComponent("Test.srm")
    try Data("save".utf8).write(to: local)
    let remote = "/userdata/saves/Player's Test.srm"
    for interrupted in [true, false] {
        let runner = MockProcessRunner { _, args in
            let cmd = args.last ?? ""
            if args.first == "push" {
                try expect(cmd.hasPrefix("/userdata/saves/.knulli-partial-"), "never push directly over the destination")
                if interrupted { throw ConnectorError.cancelled }
                return ProcessResult(exitCode: 0, stdout: "1 file pushed", stderr: "")
            }
            try expect(args.first == "shell" && !cmd.contains("rm "), "source cannot be removed")
            try expect(cmd.contains("test ! -e " + RemotePath.quoteForShell(remote)), "no clobber")
            if cmd.contains("mv --") {
                try expect(!interrupted && cmd.contains("stat -c %s") && cmd.contains("= '4'"), "only publish after size check")
            }
            return try success(cmd)
        }
        let client = AdbClient(adbURL: URL(fileURLWithPath: "/tmp/mock"), runner: runner)
        do {
            _ = try await client.upload(local: local, to: remote)
            try expect(!interrupted, "interrupted upload must report failure")
        } catch ConnectorError.cancelled {
            try expect(interrupted, "unexpected cancellation")
        }
        try expectEqual(try Data(contentsOf: local), Data("save".utf8))
    }
}

private actor ProbeRunner: ProcessRunning {
    private let failures: [ConnectorError]
    private(set) var attempts = 0

    init(_ failures: [ConnectorError]) {
        self.failures = failures
    }

    func run(
        executable: URL, arguments: [String], timeout: TimeInterval?,
        onOutput: (@Sendable (String) -> Void)?, environment: [String: String]?
    ) async throws -> ProcessResult {
        attempts += 1
        if attempts <= failures.count {
            let failure = failures[attempts - 1]
            if case let .adbFailed(message) = failure {
                return ProcessResult(exitCode: 255, stdout: "", stderr: message)
            }
            throw failure
        }
        guard let command = arguments.last, command.contains("test -d /userdata") else {
            throw Expectation.failed("Only the read-only firmware probe can be repeated.")
        }
        return try success(command)
    }
}

private func mockSSH(_ runner: ProbeRunner) throws -> SshClient {
    try SshClient(host: "192.0.2.10", runner: runner, pinnedHosts: URL(fileURLWithPath: "/mock/pin"),
                  identity: URL(fileURLWithPath: "/mock/identity"))
}

func testWiFiTransientProbe() async throws {
    for failure in [ConnectorError.timeout, .adbFailed("ssh: connect to host: Operation timed out")] {
        let runner = ProbeRunner([failure])
        let client = try mockSSH(runner)
        try await client.verifyConnection()
        try expectEqual(await runner.attempts, 2)
    }
    let unavailable = ProbeRunner([.timeout, .timeout])
    let client = try mockSSH(unavailable)
    try expect(!(await client.canUseKey()), "two timeouts must report disconnection")
    try expectEqual(await unavailable.attempts, 2)
}

func testWiFiNeverRetriesTrustFailuresOrCommands() async throws {
    for failure in [ConnectorError.adbFailed("Host key verification failed."),
                    .adbFailed("Permission denied (publickey)."), .cancelled] {
        let runner = ProbeRunner([failure])
        let client = try mockSSH(runner)
        try expect(!(await client.canUseKey()), "trust, authentication and cancellation must fail closed")
        try expectEqual(await runner.attempts, 1)
    }
    let runner = ProbeRunner([.timeout])
    let client = try mockSSH(runner)
    do {
        try await client.mkdir(path: "/userdata/saves/test")
        throw Expectation.failed("timed-out write should fail")
    } catch ConnectorError.timeout {}
    try expectEqual(await runner.attempts, 1)
}
