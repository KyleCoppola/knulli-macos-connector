import Foundation
import KnulliCore

func testIgnoresDotfilesAndAppleDouble() throws {
    try expect(SyncPlanner.shouldIgnore(".DS_Store"), "ds store")
    try expect(SyncPlanner.shouldIgnore("snes/._game.srm"), "apple double")
    try expect(!SyncPlanner.shouldIgnore("snes/game.srm"), "real save")
}

func testSkipsUnchangedFiles() throws {
    let stamp = Date(timeIntervalSince1970: 1_700_000_000)
    let local = SyncFileMeta(relativePath: "snes/game.srm", size: 100, modified: stamp)
    let remote = SyncFileMeta(relativePath: "snes/game.srm", size: 100, modified: stamp.addingTimeInterval(1))
    let plan = SyncPlanner.plan(pairs: [SyncPair(relativePath: local.relativePath, local: local, remote: remote)])
    try expectEqual(plan.actions.count, 0)
    try expectEqual(plan.skippedUnchanged, 1)
}

func testPrefersNewerDeviceSave() throws {
    let older = Date(timeIntervalSince1970: 1_700_000_000)
    let newer = older.addingTimeInterval(60)
    let local = SyncFileMeta(relativePath: "gba/game.srm", size: 80, modified: older)
    let remote = SyncFileMeta(relativePath: "gba/game.srm", size: 90, modified: newer)
    let plan = SyncPlanner.plan(pairs: [SyncPair(relativePath: local.relativePath, local: local, remote: remote)])
    try expectEqual(plan.actions.count, 1)
    try expectEqual(plan.actions[0].direction, .toMac)
    try expectEqual(plan.actions[0].reason, .remoteNewer)
}

func testPrefersNewerMacSave() throws {
    let older = Date(timeIntervalSince1970: 1_700_000_000)
    let newer = older.addingTimeInterval(90)
    let local = SyncFileMeta(relativePath: "gba/game.srm", size: 80, modified: newer)
    let remote = SyncFileMeta(relativePath: "gba/game.srm", size: 80, modified: older)
    switch SyncPlanner.decide(SyncPair(relativePath: local.relativePath, local: local, remote: remote)) {
    case let .copy(direction, reason, _):
        try expectEqual(direction, .toDevice)
        try expectEqual(reason, .localNewer)
    case .unchanged:
        throw Expectation.failed("should copy newer mac save")
    }
}

func testSkipsWhenLedgerShowsNeitherSideChanged() throws {
    let local = SyncFileMeta(relativePath: "snes/game.srm", size: 128, modified: Date(timeIntervalSince1970: 1_800_000_000))
    let remote = SyncFileMeta(relativePath: "snes/game.srm", size: 128, modified: Date(timeIntervalSince1970: 1_700_000_000))
    let ledger = SyncLedgerEntry(local: local, remote: remote)
    let pair = SyncPair(relativePath: local.relativePath, local: local, remote: remote)
    let plan = SyncPlanner.plan(pairs: [pair], ledger: [SyncPlanner.syncKey(local.relativePath): ledger])
    try expectEqual(plan.actions.count, 0)
    try expectEqual(plan.skippedUnchanged, 1)
    try expect(SyncPlanner.sameSizeClockMismatch(pair), "clocks differ")
}

func testParsesMd5SumListing() throws {
    let output = """
    aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  /userdata/saves/snes/game.srm
    cccccccccccccccccccccccccccccccc */userdata/saves/gba/example.srm
    """
    let hashes = AdbParser.parseChecksums(output, root: "/userdata/saves")
    try expectEqual(hashes["snes/game.srm"], "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
    try expectEqual(hashes["gba/example.srm"], "cccccccccccccccccccccccccccccccc")
}

func testCopiesMissingSidesWithoutDeleting() throws {
    let stamp = Date(timeIntervalSince1970: 1_700_000_100)
    let onlyMac = SyncFileMeta(relativePath: "snes/new.srm", size: 10, modified: stamp)
    let onlyDevice = SyncFileMeta(relativePath: "snes/old.srm", size: 12, modified: stamp)
    let plan = SyncPlanner.plan(
        pairs: SyncPlanner.pairs(local: [onlyMac], remote: [onlyDevice])
    )
    try expectEqual(plan.toDeviceCount, 1)
    try expectEqual(plan.toMacCount, 1)
    try expect(plan.actions.allSatisfy { $0.reason == .missingOnDevice || $0.reason == .missingOnMac }, "union copy")
}

func testParsesRecursiveStatAndIgnoresHidden() throws {
    let output = """
    1700000000.2500000000 128 /userdata/saves/snes/game.srm
    1700000001 8 /userdata/saves/.DS_Store
    1700000100 256 /userdata/saves/gba/example.srm
    """
    let items = AdbParser.parseRecursiveStat(output, root: "/userdata/saves")
    try expectEqual(items.map(\.relativePath), ["snes/game.srm", "gba/example.srm"])
    try expectEqual(items[0].size, 128)

    let crlf = "1700000000.2500000000 128 /userdata/saves/snes/game.srm\r\n"
    let crlfItems = AdbParser.parseRecursiveStat(crlf, root: "/userdata/saves")
    try expectEqual(crlfItems.map(\.relativePath), ["snes/game.srm"])
}

func testScreenshotListingDoesNotNestTheBackupFolder() throws {
    let output = """
    1700000000 10 /userdata/screenshots/snes/shot.png
    1700000001 10 /media/ROMS/screenshots/gba/other.png
    1700000002 10 /userdata/screenshots/screenshots/shot.png
    1700000003 10 /screenshots/again.png
    1700000004 10 /userdata/screenshots/userdata/screenshots/deep.png
    """
    let items = AdbParser.parseRecursiveStat(output, root: "/userdata/screenshots")
    try expectEqual(items.map(\.relativePath).sorted(), ["again.png", "gba/other.png", "snes/shot.png"])

    let share = AdbParser.parseRecursiveStat(
        "1700000000 10 /userdata/screenshots/shot.png\n",
        root: "/userdata"
    )
    try expectEqual(share.map(\.relativePath), ["screenshots/shot.png"])

    let layout = StorageLayout(shareDevice: "DEV A123-B456", shareRoot: "/userdata", label: "ROMS")
    try expectEqual(layout.relocate("/media/ROMS/screenshots"), "/userdata/screenshots")
    try expectEqual(
        layout.remap(["/media/ROMS/screenshots", "/userdata/screenshots", "/media/ROMS/saves"]),
        ["/userdata/screenshots", "/userdata/saves"]
    )
}

func testParsesLanIPv4() throws {
    let output = "2: wlan0    inet 192.0.2.40/24 brd 192.0.2.255\n127.0.0.1"
    try expectEqual(AdbParser.parseIPv4Addresses(output), ["192.0.2.40"])
    let interfaces = AdbParser.parseInterfaceAddresses("3: wlan0    inet 198.51.100.20/24 brd 198.51.100.255 scope global wlan0\n4: usb0    inet 203.0.113.1/24 scope global usb0\n")
    try expectEqual(interfaces.first?.name, "wlan0")
    try expectEqual(interfaces.first?.address, "198.51.100.20")
}

func testChoosesWifiOnTheMacSubnet() throws {
    let device = [
        InterfaceAddress(name: "usb0", address: "203.0.113.129", prefix: 24),
        InterfaceAddress(name: "wlan0", address: "198.51.100.20", prefix: 24),
        InterfaceAddress(name: "wlan1", address: "192.0.2.20", prefix: 24),
    ]
    let mac = [InterfaceAddress(name: "en0", address: "192.0.2.8", prefix: 24)]
    try expectEqual(DeviceAgent.chooseLanIP(device: device, mac: mac), "192.0.2.20")
    try expectEqual(DeviceAgent.chooseLanIP(device: device, mac: [InterfaceAddress(name: "en0", address: "203.0.113.4", prefix: 24)]), nil)
}

func testSleepDoesNotLookLikeAnEmptyDevice() throws {
    let message = "adb: error: failed to get feature set: device 'ACACACACAC' not found"
    try expect(AdbLink.isDeviceMissing(message), "sleep drops the USB device")
    try expect(!AdbLink.isDeviceMissing("total 0"), "an empty folder is a real listing")
}

func testSyncLampCyclesKnownColorsThenFlashesGreen() throws {
    let working = DeviceAgent.ledCommand(.working)
    try expect(working.contains("ACTION=working"), "sync starts the lamp")
    try expect(working.contains("255 0 0"), "the sweep includes red")
    try expect(working.contains("255 255 0"), "yellow is red and green together")
    try expect(working.contains("0 255 0"), "the sweep includes green")
    try expect(working.contains("work_led"), "the RG34XX power lamp can blink")
    try expect(working.contains("trap \"\" HUP"), "the blink keeps going after the command returns")
    let finished = DeviceAgent.ledCommand(.finished)
    try expect(finished.contains("ACTION=finished"), "a finished sync flashes the lamp")
    try expect(finished.contains("i\" -lt 3"), "completion is three flashes")
    let restore = DeviceAgent.ledCommand(.restore)
    try expect(restore.contains("ACTION=restore"), "a failed sync puts the lamp back")
    try expect(restore.contains("led_state"), "the power lamp returns to the Knulli setting")
    try expect(restore.contains("echo \"$level\" > \"$LED\""), "the saved on or off level is written back")
    try expect(restore.contains("owns_process") && restore.contains("KNULI_LED_LOOP"), "verify the lamp process before signalling")
    try expect(restore.contains("kill -9"), "the blink is stopped before that level is restored")
}

func testDeviceToastUsesEmulationStationNotify() throws {
    let command = DeviceAgent.toastCommand(message: "Syncing saves 2/10. Keep the device on")
    try expect(command.contains("http://127.0.0.1:1234/notify"), "uses the Knulli popup")
    try expect(command.contains("http://127.0.0.1:1234/runningGame"), "a game holds the popup until the menu is back")
    try expect(command.contains("Syncing saves 2/10. Keep the device on"), "includes the progress")
    let nasty = DeviceAgent.toastCommand(message: "a'; $(reboot)")
    try expect(nasty.contains("'a reboot'"), "the message stays one argument")
    try expect(!nasty.contains("$(reboot)"), "the message cannot run another command")
    try expect(nasty.contains("http://127.0.0.1:1234/notify"), "the popup request remains")
}

func testOSRestoreUsesTheMacBackupFolder() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
    guard let date = calendar.date(from: DateComponents(year: 2026, month: 10, day: 28)) else {
        throw Expectation.failed("date")
    }
    let name = OSRestoreLocation.folderName(device: "RG34XX", version: "gladiator ii", date: date, calendar: calendar)
    try expect(name == "OS Restore 2026-10-28 RG34XX gladiator-ii", "the folder names the day, device, and version")
    let backup = URL(fileURLWithPath: "/fixtures/mac/Example Archive", isDirectory: true)
    let url = OSRestoreLocation.url(macBackupFolder: backup, device: "RG34XX", version: "gladiator-ii", date: date)
    try expect(url?.path.hasPrefix(backup.path) == true, "the restore point stays inside the Mac backup folder")
    try expect(OSRestoreLocation.url(macBackupFolder: nil, device: "RG34XX", version: "1") == nil, "a missing backup folder blocks the restore point")
    let second = OSRestoreLocation.uniqueName(name, existing: [name])
    try expect(second == name + " 2", "a second restore the same day gets its own folder")
}

func testUnseenSyncToastsCollapseToOne() throws {
    var queue = DeviceAgent.HandheldToastQueue()
    queue.beginSync()
    queue.endSync(copied: 2, failed: false)
    try expect(queue.pendingMessage() == "Synced 2 files. Safe to turn off", "the first sync reports its files")
    queue.beginSync()
    try expect(queue.pendingMessage() == DeviceAgent.HandheldToastQueue.syncing, "a new sync replaces the all-clear")
    queue.endSync(copied: 2, failed: false)
    try expect(queue.pendingMessage() == "Synced 4 files. Safe to turn off", "unseen syncs add their file counts")
    try expect(queue.shouldPost(), "the combined toast still needs to be shown")
    queue.markPosted()
    try expect(!queue.shouldPost(), "a shown toast is not sent again")
    queue.beginSync()
    queue.endSync(copied: 2, failed: false)
    try expect(queue.pendingMessage() == "Synced 2 files. Safe to turn off", "a toast that was shown is not counted again")
    queue.markPosted()
    queue.beginSync()
    queue.endSync(copied: 0, failed: true)
    try expect(queue.pendingMessage() == DeviceAgent.HandheldToastQueue.problem, "a problem replaces the all-clear")
}

private func sampleRelease(name: String, tag: String, size: Int64 = 10) -> PublishedAsset {
    PublishedAsset(
        releaseTag: tag,
        name: name,
        downloadURL: URL(string: "https://example.com/\(name)")!,
        byteSize: size
    )
}

func testMinorUpdateSelectsTheMatchingBootPackage() throws {
    let rg34 = "knulli-h700-rg34xx-gladiator-ii-20250813_boot.tar.gz"
    let rg34sp = "knulli-h700-rg34xx-sp-gladiator-ii-20250813_boot.tar.gz"
    let assets = [
        sampleRelease(name: rg34, tag: "20250813"),
        sampleRelease(name: rg34 + ".sha256", tag: "20250813", size: 65),
        sampleRelease(name: rg34sp, tag: "20250813"),
        sampleRelease(name: rg34sp + ".sha256", tag: "20250813", size: 65),
        sampleRelease(name: "knulli-h700-rg34xx-gladiator-ii-20250813.img.gz", tag: "20250813"),
        sampleRelease(name: "knulli-h700-rg34xx-scarab-20260511.img.gz", tag: "20260511"),
        sampleRelease(name: "knulli-h700-rg34xx-sp-scarab-20260511.img.gz", tag: "20260511"),
    ]
    let decision = FirmwareCatalog.decide(board: "rg34xx", installedVersion: "20250506", assets: assets)
    guard case let .minor(offer, reflash) = decision else {
        throw Expectation.failed("expected a minor boot package, got \(decision)")
    }
    try expectEqual(offer.assetName, rg34)
    try expectEqual(offer.versionStamp, 20250813)
    try expectEqual(offer.checksumKind, .sha256)
    try expectEqual(reflash, "20260511")
    try expect(!FirmwareCatalog.isBootPackage(rg34 + ".sha256"), "checksum sidecar is not a boot package")
    try expect(!FirmwareCatalog.isBootPackage("knulli-h700-rg34xx-scarab-20260511.img.gz"), "a full image is not a boot package")
    try expect(FirmwareCatalog.isFullImage("knulli-h700-rg34xx-scarab-20260511.img.gz"), "img.gz is a reflash image")

    let current = FirmwareCatalog.decide(board: "rg34xx", installedVersion: "20250813", assets: assets)
    guard case let .reflashOnly(release) = current else {
        throw Expectation.failed("a newer img-only release is refused, got \(current)")
    }
    try expectEqual(release, "20260511")
    let summary = FirmwareCatalog.summary(current, installedVersion: "20250813")
    try expect(summary.contains("leaves the card"), "reflash refusal says the card stays")
    try expect(!summary.contains("mkfs"), "reflash refusal has no format command")

    let sp = FirmwareCatalog.decide(board: "rg34xx-sp", installedVersion: "20250506", assets: assets)
    guard case let .minor(spOffer, _) = sp else {
        throw Expectation.failed("rg34xx-sp keeps its own package, got \(sp)")
    }
    try expectEqual(spOffer.assetName, rg34sp)

    let longBoard = FirmwareCatalog.decide(
        board: "sun50i-h700-anbernic-rg34xx",
        installedVersion: "20250506",
        assets: assets
    )
    guard case let .minor(longOffer, _) = longBoard else {
        throw Expectation.failed("a long board id still matches rg34xx, got \(longBoard)")
    }
    try expectEqual(longOffer.assetName, rg34)
    try expectEqual(FirmwareCatalog.versionStamp("gladiator-ii 2025/08/12 23:34"), 20250812)
    let alreadyOnThatBuild = FirmwareCatalog.decide(
        board: "rg34xx",
        installedVersion: "gladiator-ii 2025/08/12 23:34",
        assets: assets
    )
    guard case .reflashOnly = alreadyOnThatBuild else {
        throw Expectation.failed("the version file date is the release already installed, got \(alreadyOnThatBuild)")
    }
    try expectEqual(
        FirmwareCatalog.decide(board: "rg34xx", installedVersion: "gladiator-ii", assets: assets),
        .unknownVersion
    )
    try expectEqual(
        FirmwareCatalog.decide(board: "rg34xx", installedVersion: "20260511", assets: assets),
        .upToDate
    )
}

func testLicenseAcceptanceRemembersTheVersion() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("knulli-license-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try expect(!LicenseAcceptance.isAccepted(in: root), "a missing acceptance is not accepted")
    try LicenseAcceptance.accept(in: root)
    try expect(LicenseAcceptance.isAccepted(in: root), "the current license version is accepted")
    let stale = #"{"version":"0.9"}"#
    try stale.write(to: LicenseAcceptance.fileURL(in: root), atomically: true, encoding: .utf8)
    try expect(!LicenseAcceptance.isAccepted(in: root), "an older license has to be accepted again")
}

func testMajorUpdateGuideMatchesTheCardSetup() throws {
    let page = MajorUpdateGuide.releasePage(tag: "20260511")
    try expectEqual(page?.absoluteString, "https://github.com/knulli-cfw/knulli-linux/releases/tag/20260511")
    try expectEqual(MajorUpdateGuide.guide.absoluteString, "https://knulli.org/guides/major-updates/")
    try expect(MajorUpdateGuide.releasePage(tag: "../evil") == nil, "a release tag cannot change the link")

    let single = MajorUpdateGuide.advice(shareDevice: "INTERNAL")
    try expect(single.contains("not affiliated with Knulli"), "affiliation")
    try expect(single.contains("not responsible"), "responsibility")
    try expect(single.contains("do so at your own risk"), "major update risk")
    try expect(single.contains("single SD card"), "single card")
    try expect(single.contains("replaces everything"), "single card wipe")
    try expect(single.contains("system folder"), "single system warning")
    try expect(single.contains("roms/ports"), "single ports warning")

    let dual = MajorUpdateGuide.advice(shareDevice: "DEV A123-B456")
    try expect(dual.contains("dual SD cards"), "dual card")
    try expect(dual.contains("DEV A123-B456"), "storage setting")
    try expect(dual.contains("second card"), "userdata location")
    try expect(dual.contains("Only the OS card"), "which card is reflashed")
    try expect(dual.contains("rename or delete the system folder"), "system on sd2")
    try expect(dual.contains("ports folder"), "ports on sd2")
    try expect(dual.contains("Do not reuse"), "old folders stay out")
}

func testBootPackageJSON() throws {
    let json = """
    [{"tag_name":"20250813","assets":[{"name":"knulli-h700-rg34xx-gladiator-ii-20250813_boot.tar.gz","browser_download_url":"https://example.com/boot","size":10},{"name":"ignored","browser_download_url":"not a url","size":1}]}]
    """
    let parsed = try FirmwareCatalog.publishedAssets(from: Data(json.utf8))
    try expectEqual(parsed.count, 1)
    try expectEqual(parsed[0].releaseTag, "20250813")
    try expectEqual(
        FirmwareCatalog.digest(in: "abc bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb  file\n", hexLength: 64),
        "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    )
    try expect(OSRestoreLocation.isMissingFile("adb: error: remote object '/boot/boot/batocera-boot.conf' does not exist"), "a missing boot config is skipped")
    try expect(!OSRestoreLocation.isMissingFile("adb: error: device 'ACACACACAC' not found"), "a dropped device is not treated as a missing file")

}

func testUSBStayAwakeAndFileProbe() throws {
    let missing = RemoteFileProbe.command(for: "/boot/boot/batocera-boot.conf")
    try expect(missing.contains("KNULI_YES"), "presence is printed because adb shell exit codes are unused")
    try expect(missing.contains("'/boot/boot/batocera-boot.conf'"), "the probed path is quoted")
    try expect(RemoteFileProbe.isPresent("KNULI_YES\r\n"), "yes means the file is there")
    try expect(!RemoteFileProbe.isPresent("KNULI_NO\n"), "no means the file is absent")
    try expect(!RemoteFileProbe.isPresent(""), "empty output is not a file")
    let hold = USBStayAwake.holdCommand
    try expect(hold.contains("KNULI_STAY_AWAKE"), "the holder can be identified")
    try expect(hold.contains(USBStayAwake.pausePath), "battery saver is paused while USB is up")
    try expect(hold.contains("wake_lock"), "a kernel wake lock is held")
    try expect(hold.contains("CONFIGURED"), "unplugging USB releases the pause")
    try expect(!hold.contains("pm-suspend"), "the holder must not suspend the handheld")
    try expect(!hold.contains("userdata"), "the holder does not touch card data")
    let release = USBStayAwake.releaseCommand
    try expect(release.contains("kill -9"), "quitting the app stops the holder")
    try expect(release.contains("rm -f /var/run/battery-saver/knulli-connector.pause"), "the pause file is removed")
    try expect(!release.contains("rm -rf"), "release deletes only the pause file")
    try expect(!release.contains("userdata"), "release does not touch card data")
}

func testFolderAccessPromptIsForTheApp() throws {
    let adbError = "adb: error: cannot create '/fixtures/mac/Desktop/Synthetic Archive/saves/gba/Player's Test (A, B).srm': Operation not permitted"
    try expect(MacFolderAccess.isDenied(adbError), "a desktop write denied to adb is a folder-access failure")
    try expect(!MacFolderAccess.isDenied("adb: error: device 'ACACACACAC' not found"), "a missing device is not a folder permission")
    try expect(MacFolderAccess.deniedMessage.contains("Files and Folders"), "the prompt names the Settings pane")
    try expect(MacFolderAccess.deniedMessage.contains("Knulli Connector"), "the permission is for this app")
    try expect(MacFolderAccess.settingsURLs.contains { $0.absoluteString.contains("Privacy_FilesAndFolders") }, "settings opens folder access")
    let staged = try MacFolderAccess.stagingFile(named: "Player's Test (A, B).srm")
    defer { MacFolderAccess.discard(staged) }
    try Data("save".utf8).write(to: staged)
    let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("knulli-access-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("Player's Test (A, B).srm")
    defer { try? FileManager.default.removeItem(at: destination.deletingLastPathComponent()) }
    try MacFolderAccess.install(staged: staged, at: destination)
    try expect(FileManager.default.fileExists(atPath: destination.path), "the app places the save, including an apostrophe in the name")
}

func testRenameSelectionCardSetupAndSystemFolder() throws {
    let single = BootShareConfig(shareDevice: "INTERNAL")
    try expectEqual(single.cardKind, "Single SD card")
    try expect(single.cardDetail.contains("INTERNAL"), "single setting")
    try expect(single.cardDetail.contains("OS card"), "single location")

    let dual = BootShareConfig(shareDevice: "DEV A123-B456")
    try expectEqual(dual.cardKind, "Dual SD cards")
    try expect(dual.cardDetail.contains("DEV A123-B456"), "dual setting")
    try expect(dual.cardDetail.contains("second card"), "dual location")

    let split = BootShareConfig(shareDevice: "DEVICES")
    try expect(split.cardDetail.contains("split"), "split folders")
    let external = BootShareConfig(shareDevice: "ANYEXTERNAL")
    try expectEqual(external.cardKind, "Dual SD cards")

    let share = "/userdata"
    let saves = "/userdata/saves"
    let roms = "/userdata/roms"
    let system = "/userdata/system"
    let on = SyncSelection.toggle(path: share, shareRoot: share, included: [saves, roms], hidden: nil)
    try expectEqual(on.included, [share])
    try expectEqual(on.hidden, [saves, roms])
    let off = SyncSelection.toggle(path: share, shareRoot: share, included: on.included, hidden: on.hidden)
    try expectEqual(off.included, [saves, roms])
    try expect(off.hidden == nil, "selection restored")
    let picked = SyncSelection.toggle(path: system, shareRoot: share, included: on.included, hidden: on.hidden)
    try expect(picked.included.contains(saves), "previous saves return")
    try expect(picked.included.contains(roms), "previous roms return")
    try expect(picked.included.contains(system), "system stays selected")
    try expect(!picked.included.contains(share), "userdata turns off")
    try expect(picked.hidden == nil, "exclusive mode ends")

    let paths = Set(KnulliPaths.shortcuts.map(\.path))
    try expect(paths.contains(KnulliPaths.system), "system shortcut")
    try expect(KnulliPaths.folderNames.contains("system"), "system can move with the share")
    try expectEqual(FileNameRules.problem(with: "Tony Hawk"), nil)
    try expect(FileNameRules.problem(with: "a/b") != nil, "slash rejected")
    try expect(FileNameRules.problem(with: "..") != nil, "dotdot rejected")
    try expect(FileNameRules.problem(with: "   ") != nil, "blank rejected")
}

private extension Optional {
    func orThrow(_ message: String) throws -> Wrapped {
        guard let self else { throw Expectation.failed(message) }
        return self
    }
}
