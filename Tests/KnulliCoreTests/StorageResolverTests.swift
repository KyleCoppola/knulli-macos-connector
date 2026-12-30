import Foundation
import KnulliCore

func testParsesInternalBootConf() throws {
    let conf = """
    ## comment
    sharedevice=INTERNAL
    autoresize=true
    """
    let parsed = StorageResolver.parseBootConf(conf)
    try expectEqual(parsed.shareDevice, "INTERNAL")
    try expectEqual(parsed.mode, .internalShare)
}

func testParsesExternalAndDevicesBootConf() throws {
    let conf = """
    sharedevice=ANYEXTERNAL
    sharedevice_part1=SHARE@11111111-aaaa-bbbb-cccc-dddddddddddd
    sharedevice_part2=ROMS@22222222-aaaa-bbbb-cccc-dddddddddddd:/Documents/roms
    sharedevice_part3=SAVES@abcd-1234
    """
    let parsed = StorageResolver.parseBootConf(conf)
    try expectEqual(parsed.mode, .anyExternal)
    try expectEqual(parsed.parts.count, 3)
    try expectEqual(parsed.parts[1].keyword, "ROMS")
    try expectEqual(parsed.parts[1].path, "/Documents/roms")
    try expectEqual(parsed.parts[2].uuid, "abcd-1234")

    let dev = StorageResolver.parseBootConf("sharedevice=DEV 22222222-aaaa-bbbb-cccc-dddddddddddd")
    try expectEqual(dev.mode, .dev)
    try expectEqual(dev.shareUUID, "22222222-aaaa-bbbb-cccc-dddddddddddd")
}

func testResolvesDualSdWhenUserdataIsEmptyInternal() throws {
    let layout = StorageResolver.resolve(
        boot: BootShareConfig(shareDevice: "INTERNAL"),
        candidates: [
            StorageCandidate(path: "/userdata", markers: ["roms", "saves", "system"]),
            StorageCandidate(path: "/media/SHARE", markers: ["roms", "roms+", "saves", "saves+", "bios", "system", "system+"]),
        ],
        mounts: ["/dev/mmcblk1p1": ["/media/SHARE"]],
        labels: ["share": ["/dev/mmcblk1p1"]],
        uuids: [:]
    )
    try expectEqual(layout.shareRoot, "/media/SHARE")
    try expectEqual(layout.relocate("/userdata/saves"), "/media/SHARE/saves")
    try expectEqual(layout.relocate("/userdata/saves/snes/game.srm"), "/media/SHARE/saves/snes/game.srm")
    try expect(layout.shortcuts.contains(where: { $0.title == "Saves" && $0.path == "/media/SHARE/saves" }), "saves shortcut")
}

func testKeepsUserdataWhenItAlreadyHasGameData() throws {
    let layout = StorageResolver.resolve(
        boot: BootShareConfig(shareDevice: "ANYEXTERNAL"),
        candidates: [
            StorageCandidate(path: "/userdata", markers: ["roms", "roms+", "saves", "saves+", "system+"]),
            StorageCandidate(path: "/media/BATOCERA", markers: ["SHARE"]),
        ],
        mounts: [:] as [String: [String]],
        labels: [:] as [String: [String]],
        uuids: [:]
    )
    try expectEqual(layout.shareRoot, "/userdata")
    try expectEqual(layout.relocate("/userdata/saves"), "/userdata/saves")
}

func testResolvesDevicesPartsOntoSeparateMounts() throws {
    let boot = StorageResolver.parseBootConf("""
    sharedevice=DEVICES
    sharedevice_part1=SHARE@aaa-111
    sharedevice_part2=ROMS@bbb-222
    sharedevice_part3=SAVES@ccc-333:/keep/saves
    """)
    let layout = StorageResolver.resolve(
        boot: boot,
        candidates: [
            StorageCandidate(path: "/userdata", markers: ["system"]),
            StorageCandidate(path: "/media/SHARE", markers: ["system+"]),
            StorageCandidate(path: "/media/GAMES", markers: ["roms+"]),
        ],
        mounts: [
            "/dev/mmcblk0p2": ["/media/SHARE"],
            "/dev/mmcblk1p1": ["/media/GAMES"],
            "/dev/sda1": ["/media/SAVES"],
        ],
        labels: [:] as [String: [String]],
        uuids: [
            "aaa-111": "/dev/mmcblk0p2",
            "bbb-222": "/dev/mmcblk1p1",
            "ccc-333": "/dev/sda1",
        ]
    )
    try expectEqual(layout.shareRoot, "/media/SHARE")
    try expectEqual(layout.path(for: "roms"), "/media/GAMES")
    try expectEqual(layout.path(for: "saves"), "/media/SAVES/keep/saves")
    try expectEqual(layout.remap(["/userdata/saves", "/userdata/roms"]), ["/media/SAVES/keep/saves", "/media/GAMES"])
}

func testParsesStorageProbeAndNamedDevice() throws {
    let probe = """
    ===BOOT===
    FILE /boot/batocera-boot.conf
    sharedevice=SHARE - 25.6G
    ===MOUNTS===
    /dev/mmcblk0p2 /userdata ext4 rw
    /dev/mmcblk1p1 /media/SHARE exfat rw
    ===BLKID===
    /dev/mmcblk0p2: LABEL="SHARE" UUID="1111-AAAA" TYPE="ext4"
    /dev/mmcblk1p1: LABEL="SHARE" UUID="2222-BBBB" TYPE="exfat"
    ===CANDIDATES===
    CAND|/userdata| roms saves system
    CAND|/media/SHARE| roms roms+ saves saves+ bios system+
    """
    let layout = StorageResolver.resolve(probe: probe)
    try expectEqual(layout.shareRoot, "/media/SHARE")
    try expect(layout.label.contains("SHARE"), layout.label)
}

func testPrefersUserdataWhenDevUuidIsMountedInSeveralPlaces() throws {
    let boot = StorageResolver.parseBootConf("sharedevice=DEV A123-B456")
    let layout = StorageResolver.resolve(
        boot: boot,
        candidates: [
            StorageCandidate(path: "/userdata", markers: ["roms+", "saves+", "bios+", "system+"]),
            StorageCandidate(path: "/media/ROMS", markers: ["roms+", "saves+", "bios+", "system+"]),
            StorageCandidate(path: "/media/SHARE", markers: ["roms", "saves", "bios", "system"]),
        ],
        mounts: [
            "/dev/mmcblk1p1": ["/var/batocerafs", "/userdata", "/media/ROMS"],
            "/dev/mmcblk0p4": ["/media/SHARE"],
        ],
        labels: ["roms": ["/dev/mmcblk1p1"], "share": ["/dev/mmcblk0p4"]],
        uuids: ["A123-B456": "/dev/mmcblk1p1", "F123-A456": "/dev/mmcblk0p4"]
    )
    try expectEqual(layout.shareRoot, "/userdata")
    try expectEqual(layout.relocate("/userdata/saves/gba"), "/userdata/saves/gba")
}

func testMacFoldersIncludeBackupAndExtras() throws {
    let extras = [MacFolderItem(title: "ROMs", path: "/fixtures/mac/ROMs", symbol: "gamecontroller")]
    let items = MacFolders.shortcuts(extras: extras, backupFolderPath: "/fixtures/mac/Knulli Backup")
    try expect(items.contains(where: { $0.title == "Home" }), "home")
    try expect(items.contains(where: { $0.path == "/fixtures/mac/ROMs" && $0.removable }), "custom roms")
    try expect(items.contains(where: { $0.path == "/fixtures/mac/Knulli Backup" }), "backup pin")
    let added = MacFolders.adding(MacFolderSettings(), url: URL(fileURLWithPath: "/fixtures/mac/ROMs"))
    try expectEqual(added.extra.count, 1)
    let removed = MacFolders.removing(added, path: "/fixtures/mac/ROMs")
    try expectEqual(removed.extra.count, 0)
}
