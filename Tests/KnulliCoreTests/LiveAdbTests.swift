import CryptoKit
import Foundation
import KnulliCore

func testAdbVersionIfInstalled() async throws {
    guard let location = try PlatformTools().locateExisting() else {
        throw SkipTest(reason: "adb is not installed on this Mac")
    }
    let client = AdbClient(adbURL: location.adbURL)
    let version = try await client.version()
    let lowered = version.lowercased()
    try expect(
        lowered.contains("android debug bridge") || lowered.contains("version"),
        "unexpected adb version output: \(version)"
    )
}

private func connectedUSB() async throws -> AdbClient {
    guard ProcessInfo.processInfo.environment["KNULLI_LIVE_USB"] == "1" else {
        throw SkipTest(reason: "read-only USB test, opt in with KNULLI_LIVE_USB=1")
    }
    guard let location = try PlatformTools().locateExisting() else { throw ConnectorError.adbNotFound }
    let client = AdbClient(adbURL: location.adbURL)
    try await client.startServer()
    let devices = try await client.devices().filter {
        !$0.isNetwork && $0.isReady && AdbDevice.isLikelyKnulli(product: $0.product, model: $0.model)
    }
    guard devices.count == 1, let ready = devices.first else {
        throw Expectation.failed("Connect exactly one KNULLI USB device.")
    }
    let target = client.targeting(serial: ready.serial)
    try await target.verifyHandheld()
    return target
}

func testDeviceProbeIfAttached() async throws {
    let target = try await connectedUSB()
    let info = try await target.probe()
    try expect(info.board != nil && info.version != nil, "expected board and firmware")
    let items = try await target.list(path: KnulliPaths.userdata)
    try expect(items.contains(where: { $0.isDirectory && $0.name == "roms" }), "missing ROM directory")
    // Never print keys, device addresses, serials, mount IDs, or file names.
    let output = try await target.checkedShell(SshIdentity.hostKeyCommand, timeout: 10)
    _ = try SshIdentity.publicKey(in: output)
}

func testDeviceListsSaveFilesIfAttached() async throws {
    let target = try await connectedUSB()
    let layout = StorageResolver.resolve(probe: try await target.captureStorageProbe())
    let saves = try await target.list(path: layout.savesPath)
    let files = try await target.listFilesRecursive(path: layout.savesPath)
    let ignored = try await target.checkedShell("find \(RemotePath.quoteForShell(layout.savesPath)) -type f -name '.*' | wc -l", timeout: 60)
    print("Hidden files in saves: \(ignored.trimmingCharacters(in: .whitespacesAndNewlines))")
    print("USB inventory: \(saves.count) top-level items, \(files.count) syncable save files")
    try expect(!saves.isEmpty && !files.isEmpty, "Expected populated save storage for this live test")
    let plan = SyncPlanner.plan(pairs: SyncPlanner.pairs(local: [], remote: files))
    try expectEqual(plan.toDeviceCount, 0)
    try expectEqual(plan.toMacCount, files.count)
}

func testReadOnlyUSBDownload() async throws {
    let target = try await connectedUSB()
    let local = try MacFolderAccess.stagingFile(named: "board.txt")
    defer { MacFolderAccess.discard(local) }
    _ = try await target.pull(remote: "/boot/boot/batocera.board", local: local, onProgress: { _ in })
    let board = try String(contentsOf: local, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    let info = try await target.probe()
    try expect(!board.isEmpty && board == info.board, "USB download must match the board probe")
}

// Requires an existing authorized Mac identity. No new keys, login fallback, helper or saved pairing.
func testReadOnlyWiFi() async throws {
    let environment = ProcessInfo.processInfo.environment
    guard environment["KNULLI_LIVE_WIFI"] == "1" else {
        throw SkipTest(reason: "read-only Wi-Fi test, opt in with KNULLI_LIVE_WIFI=1")
    }
    let key = try SshIdentity.supportDirectory().appendingPathComponent("id_ed25519")
    guard FileManager.default.isReadableFile(atPath: key.path) else {
        throw Expectation.failed("No pre-existing app identity")
    }
    let usb: AdbClient?
    let host: String
    let hosts: URL
    var temporaryPin: URL?
    defer { if let temporaryPin { MacFolderAccess.discard(temporaryPin) } }
    if environment["KNULLI_LIVE_USB"] == "1" {
        let wired = try await connectedUSB()
        usb = wired
        guard let ip = DeviceAgent.chooseLanIP(device: await wired.interfaceAddresses(), mac: HostNetwork.interfaces()) else {
            throw Expectation.failed("Device and Mac are not on the same subnet")
        }
        host = ip
        let hostKey = try SshIdentity.publicKey(in: await wired.checkedShell(SshIdentity.hostKeyCommand, timeout: 10))
        hosts = try MacFolderAccess.stagingFile(named: "test pinned host")
        temporaryPin = hosts
        try Data("knulli-usb-paired \(hostKey)\n".utf8).write(to: hosts)
    } else {
        usb = nil
        let settings = SyncSettingsStore.load()
        guard settings.agentInstalled, let ip = settings.lastDeviceIP, DeviceAgent.isIPv4(ip) else {
            throw Expectation.failed("Pair the handheld over USB first.")
        }
        let address = InterfaceAddress(name: "wlan0", address: ip, prefix: 32)
        guard HostNetwork.interfaces().contains(where: {
            DeviceAgent.isUsefulInterface($0) && ip != $0.address && DeviceAgent.sharesSubnet(address, $0)
        }) else {
            throw Expectation.failed("Saved handheld address is outside the Mac's network.")
        }
        host = ip
        if let path = environment["KNULLI_TEST_PIN_FILE"] {
            hosts = URL(fileURLWithPath: path)
        } else {
            hosts = try SshIdentity.knownHostsURL()
        }
        guard FileManager.default.isReadableFile(atPath: hosts.path) else {
            throw Expectation.failed("Missing host key. Pair over USB before testing.")
        }
    }
    let ssh = try SshClient(host: host, pinnedHosts: hosts, identity: key)
    var step = "host check"
    do {
        try await ssh.verifyConnection()
        step = "SCP board download"
        let local = try MacFolderAccess.stagingFile(named: "board over Wi-Fi.txt")
        defer { MacFolderAccess.discard(local) }
        _ = try await ssh.pull(remote: "/boot/boot/batocera.board", local: local, onProgress: nil)
        let data = try Data(contentsOf: local)
        let board = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let checksum = try await ssh.checkedShell("sha256sum /boot/boot/batocera.board", timeout: 10)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        try expect(checksum.hasPrefix(digest + " "), "Wi-Fi board checksum mismatch")
        step = "board and firmware probe"
        let info = try await ssh.probe()
        try expect(board.lowercased() == "rg34xx" && board == info.board, "Expected a matching RG34XX board")
        try expect(info.version?.isEmpty == false && info.disk != nil, "Missing firmware or disk usage")
        step = "storage probe"
        let layout = StorageResolver.resolve(probe: try await ssh.captureStorageProbe())
        step = "SSH inventory"
        let remote = try await ssh.listFilesRecursive(path: layout.savesPath)
        try expect(!remote.isEmpty, "Expected populated save storage for this live test")
        try SyncPlanner.validateInventory(remote)
        let first = SyncPlanner.plan(pairs: SyncPlanner.pairs(local: [], remote: remote))
        try expect(first.toMacCount == remote.count && first.toDeviceCount == 0, "Unexpected first backup plan")
        let next = SyncPlanner.plan(pairs: SyncPlanner.pairs(local: remote, remote: remote))
        try expect(next.actions.isEmpty, "Matching snapshots should require no transfers")
        if let usb {
            step = "USB comparison"
            let wiredInfo = try await usb.probe()
            try expect(board == wiredInfo.board, "Wi-Fi download must match USB board")
            let wired = try await usb.listFilesRecursive(path: layout.savesPath)
            try expect(Set(remote) == Set(wired), "USB and Wi-Fi save metadata should match")
        }
        step = "reconnect"
        try await ssh.verifyConnection()
        print("Wi-Fi verified board SHA-256, \(remote.count) save metadata entries, backup plans and reconnect")
    } catch let error as Expectation {
        throw error
    } catch {
        let message = error.localizedDescription.lowercased()
        let reason = ["timed out", "no route to host", "connection refused", "connection closed", "host key verification failed",
                      "permission denied", "connection reset", "broken pipe", "incomplete file listing", "not found"]
            .first(where: { message.contains($0) }) ?? "unconfirmed operation"
        throw Expectation.failed("Wi-Fi \(step) failed (\(reason)).")
    }
}
