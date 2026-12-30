import Foundation
import KnulliCore

func testListsDevicesThroughRunner() async throws {
    let runner = MockProcessRunner { _, arguments in
        guard arguments == ["devices", "-l"] else {
            throw Expectation.failed("unexpected arguments \(arguments)")
        }
        return ProcessResult(
            exitCode: 0,
            stdout: """
            List of devices attached
            RG34SERIAL device usb:1-1 product:batocera model:Nexus_4 device:mako
            """,
            stderr: ""
        )
    }
    let client = AdbClient(
        adbURL: URL(fileURLWithPath: "/tmp/fake-adb"),
        runner: runner
    )
    let devices = try await client.devices()
    try expectEqual(devices.count, 1)
    try expectEqual(devices[0].serial, "RG34SERIAL")
    try expect(devices[0].isReady, "device should be ready")
}

func testListsRemoteDirectoryAndQuotesPaths() async throws {
    let runner = MockProcessRunner { _, arguments in
        guard arguments.first == "shell" else {
            throw Expectation.failed("expected shell, got \(arguments)")
        }
        let command = arguments.last ?? ""
        guard command.contains("'/userdata/roms/game boy'") else {
            throw Expectation.failed("path was not quoted: \(arguments)")
        }
        if command.contains("stat -c") {
            return ProcessResult(
                exitCode: 0,
                stdout: "regular file|1024|1704067200|/userdata/roms/game boy/Sample.gb\n",
                stderr: ""
            )
        }
        return ProcessResult(
            exitCode: 0,
            stdout: """
            total 4
            -rw-r--r--    1 root     root          1024 Jan  1  2024 Sample.gb
            """,
            stderr: ""
        )
    }
    let client = AdbClient(
        adbURL: URL(fileURLWithPath: "/tmp/fake-adb"),
        runner: runner
    )
    let entries = try await client.list(path: "/userdata/roms/game boy")
    try expectEqual(entries.count, 1)
    try expectEqual(entries[0].name, "Sample.gb")
    try expectEqual(entries[0].path, "/userdata/roms/game boy/Sample.gb")
}

func testRefusesProtectedDeletes() async throws {
    let runner = MockProcessRunner { _, _ in
        throw Expectation.failed("rm should not be invoked for protected paths")
    }
    let client = AdbClient(
        adbURL: URL(fileURLWithPath: "/tmp/fake-adb"),
        runner: runner
    )
    do {
        try await client.remove(path: "/userdata", directory: true)
        throw Expectation.failed("expected protected path error for /userdata")
    } catch ConnectorError.protectedPath(let path) {
        try expectEqual(path, "/userdata")
    }
    do {
        try await client.remove(path: "/", directory: true)
        throw Expectation.failed("expected protected path error for /")
    } catch ConnectorError.protectedPath(let path) {
        try expectEqual(path, "/")
    }
}

func testPushDoesNotSkipRequestedFiles() async throws {
    let runner = MockProcessRunner { _, arguments in
        guard arguments.first == "push", !arguments.contains("--sync") else {
            throw Expectation.failed("expected unconditional push, got \(arguments)")
        }
        guard arguments.last == "/userdata/roms/gba" else {
            throw Expectation.failed("unexpected remote path \(arguments.last ?? "")")
        }
        return ProcessResult(
            exitCode: 0,
            stdout: "1 file pushed, 0 skipped. 10.0 MB/s (2048 bytes in 0.001s)",
            stderr: ""
        )
    }
    let client = AdbClient(
        adbURL: URL(fileURLWithPath: "/tmp/fake-adb"),
        runner: runner
    )
    let summary = try await client.push(
        local: URL(fileURLWithPath: "/tmp/game.gba"),
        remote: "/userdata/roms/gba"
    )
    try expectEqual(summary.files, 1)
    try expectEqual(summary.bytes, 2048)
}

func testSurfacesAdbFailureMessage() async throws {
    let runner = MockProcessRunner { _, _ in
        ProcessResult(exitCode: 1, stdout: "", stderr: "error: no devices/emulators found")
    }
    let client = AdbClient(
        adbURL: URL(fileURLWithPath: "/tmp/fake-adb"),
        runner: runner
    )
    do {
        _ = try await client.list(path: "/userdata")
        throw Expectation.failed("expected failure")
    } catch ConnectorError.adbFailed(let message) {
        try expectEqual(message, "error: no devices/emulators found")
    }
}

func testLocatesDownloadedBinaryFirst() throws {
    let downloaded = URL(fileURLWithPath: "/tmp/knulli-support/platform-tools/adb")
    let fs = MockFileSystem(
        existing: [downloaded],
        support: URL(fileURLWithPath: "/tmp/knulli-support")
    )
    let tools = PlatformTools(fileSystem: fs)
    let location = try tools.locateExisting()
    try expect(location != nil, "should find downloaded adb")
    try expectEqual(location!.source, .downloaded)
    try expectEqual(location!.adbURL, downloaded)
}

struct MockFileSystem: FileSysteming {
    let existing: Set<URL>
    let support: URL

    func fileExists(at url: URL) -> Bool {
        existing.contains(url)
    }

    func createDirectory(at _: URL) throws {}

    func applicationSupportDirectory() throws -> URL {
        support
    }
}
