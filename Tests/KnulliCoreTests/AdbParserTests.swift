import Foundation
import KnulliCore

func testParsesDevicesList() throws {
    let output = """
    List of devices attached
    F00DCAFEDECAF000        device usb:1-1 product:batocera model:Nexus_4 device:mako transport_id:1
    """
    let devices = AdbParser.parseDevices(output)
    try expectEqual(devices.count, 1)
    try expectEqual(devices[0].serial, "F00DCAFEDECAF000")
    try expectEqual(devices[0].state, .device)
    try expectEqual(devices[0].model, "Nexus_4")
    try expectEqual(devices[0].displayName, "KNULLI device")
    try expect(devices[0].isReady, "device should be ready")
}

func testPrefersKnulliWhenMultipleDevicesAreAttached() throws {
    let phone = AdbDevice(serial: "PHONE", state: .device, product: "pixel", model: "Pixel_8")
    let knulli = AdbDevice(serial: "RG34", state: .device, product: "batocera", model: "Nexus_4")
    let picked = AdbDevice.pickPreferred(from: [phone, knulli])
    try expectEqual(picked?.serial, "RG34")
}

func testPrefersUsbOverWifiWhenBothAreKnulli() throws {
    let wifi = AdbDevice(serial: "192.0.2.20:5555", state: .device, product: "batocera", model: "Nexus_4")
    let usb = AdbDevice(serial: "ACACACACAC", state: .device, product: "batocera", model: "Nexus_4")
    let picked = AdbDevice.pickPreferred(from: [wifi, usb])
    try expectEqual(picked?.serial, "ACACACACAC")
    try expect(!usb.isNetwork, "hex serial is USB")
    try expect(wifi.isNetwork, "ip serial is network")
}

func testParsesUnauthorizedAndOffline() throws {
    let output = """
    List of devices attached
    deadbeef    unauthorized
    cafe1234    offline usb:2-1
    """
    let devices = AdbParser.parseDevices(output)
    try expectEqual(devices.map(\.state), [.unauthorized, .offline])
    try expect(devices.allSatisfy { !$0.isReady }, "none should be ready")
}

func testIgnoresDaemonNoise() throws {
    let output = """
    * daemon not running; starting now at tcp:5037 *
    * daemon started successfully *
    List of devices attached
    """
    try expect(AdbParser.parseDevices(output).isEmpty, "daemon noise should be ignored")
}

func testParsesBusyboxListingWithSpacesAndSymlinks() throws {
    let output = """
    total 28
    drwxr-xr-x    1 root     root          4096 Jan  1  2024 .
    drwxr-xr-x    1 root     root          4096 Jan  1  2024 ..
    drwxr-xr-x    1 root     root          4096 Mar 15 12:01 roms
    -rw-r--r--    1 root     root         20480 Mar 15 12:02 Sample Player.txt
    lrwxrwxrwx    1 root     root             7 Jan  1  2024 SHARE -> userdata
    """
    let entries = AdbParser.parseLs(output, parentPath: "/userdata")
    try expectEqual(entries.map(\.name), ["roms", "SHARE", "Sample Player.txt"])
    try expect(entries[0].isDirectory, "roms should be a directory")
    try expectEqual(entries[0].path, "/userdata/roms")
    try expect(entries[1].isSymlink, "SHARE should be a symlink")
    try expect(entries[1].isDirectory, "SHARE symlink should be treated as a directory")
    try expectEqual(entries[2].size, 20480)
    try expectEqual(entries[2].path, "/userdata/Sample Player.txt")
}

func testParsesToyboxIsoListingAndHumanSizes() throws {
    let output = """
    total 8
    drwxr-xr-x 2 root root 4.0K 2024-10-26 12:00 snes
    -rw-r--r-- 1 root root 128K 2024-10-26 12:01 Sample Player.srm
    -rw-r--r-- 1 root root 2048 2024-10-26 12:02 game.sav
    """
    let entries = AdbParser.parseLs(output, parentPath: "/userdata/saves")
    try expectEqual(entries.map(\.name), ["snes", "game.sav", "Sample Player.srm"])
    try expect(entries[0].isDirectory, "snes should be a directory")
    try expectEqual(entries[1].size, 2048)
    try expect(entries[2].size >= 128_000, "128K should parse as bytes")
}

func testParsesQuotedLsNamesWithSpaces() throws {
    let output = """
    total 8
    -rwxrwxrwx 1 root root      0 Dec  2  2025 'Demo File (Test) (Rev 1).srm'
    -rwxrwxrwx 1 root root  32768 Dec  2  2025  Example.srm
    """
    let entries = AdbParser.parseLs(output, parentPath: "/userdata/saves/gba")
    try expectEqual(entries.map(\.name), ["Demo File (Test) (Rev 1).srm", "Example.srm"])
    try expectEqual(entries[0].path, "/userdata/saves/gba/Demo File (Test) (Rev 1).srm")
}

func testParsesFindStatListing() throws {
    let output = """
    directory|4096|1700000000|/userdata/saves/snes
    regular file|131072|1700000001|/userdata/saves/snes/game.srm
    regular empty file|0|1700000002|/userdata/saves/snes/blank.sav
    """
    let entries = AdbParser.parseFindStat(output, parentPath: "/userdata/saves/snes")
    try expectEqual(entries.map(\.name), ["blank.sav", "game.srm"])
    try expectEqual(entries[1].size, 131072)
    try expect(!entries.contains(where: { $0.isDirectory && $0.name == "snes" }), "parent folder should be skipped")
}

func testParsesDfKilobyteBlocks() throws {
    let output = """
    Filesystem           1K-blocks      Used Available Use% Mounted on
    /dev/mmcblk0p2        15123456   4123456  10987654  28% /userdata
    """
    let disk = AdbParser.parseDf(output)
    try expect(disk != nil, "df should parse")
    try expectEqual(disk!.capacityPercent, 28)
    try expectEqual(disk!.sizeBytes, 15_123_456 * 1024)
    try expectEqual(disk!.availableBytes, 10_987_654 * 1024)
    try expectEqual(disk!.mountPoint, "/userdata")
}

func testParsesPushSummary() throws {
    let output = "3 files pushed, 0 skipped. 18.2 MB/s (12345678 bytes in 0.650s)"
    let summary = AdbParser.parsePushSummary(output)
    try expect(summary != nil, "push summary should parse")
    try expectEqual(summary!.files, 3)
    try expectEqual(summary!.bytes, 12_345_678)
}
