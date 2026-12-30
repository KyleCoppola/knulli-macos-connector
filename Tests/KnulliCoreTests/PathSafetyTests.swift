import KnulliCore

func testNormalizesDotsAndSlashes() throws {
    try expectEqual(RemotePath.normalize("/userdata/roms/../bios//snes"), "/userdata/bios/snes")
    try expectEqual(RemotePath.normalize("/"), "/")
    try expectEqual(RemotePath.normalize("/userdata/."), "/userdata")
}

func testJoinsAndParents() throws {
    try expectEqual(RemotePath.join("/userdata/roms", "gba"), "/userdata/roms/gba")
    try expectEqual(RemotePath.join("/userdata/roms/", "/userdata/bios"), "/userdata/bios")
    try expectEqual(RemotePath.parent(of: "/userdata/roms/gba"), "/userdata/roms")
    try expectEqual(RemotePath.parent(of: "/userdata"), "/")
    try expectEqual(RemotePath.parent(of: "/"), "/")
    try expectEqual(RemotePath.fileName(of: "/userdata/roms/game.gba"), "game.gba")
}

func testQuotesForShell() throws {
    try expectEqual(RemotePath.quoteForShell("/userdata/roms/game boy"), "'/userdata/roms/game boy'")
    try expectEqual(RemotePath.quoteForShell("it's"), "'it'\\''s'")
}

func testProtectsSystemPaths() throws {
    try expect(PathSafety.isProtectedRemotePath("/"), "/")
    try expect(PathSafety.isProtectedRemotePath("/userdata"), "/userdata")
    try expect(PathSafety.isProtectedRemotePath("/media"), "/media")
    try expect(PathSafety.isProtectedRemotePath("/etc"), "/etc")
    try expect(!PathSafety.isProtectedRemotePath("/userdata/roms"), "roms should be deletable")
    try expect(!PathSafety.isProtectedRemotePath("/userdata/roms/gba/game.gba"), "rom files should be deletable")
    try expectThrows(ConnectorError.self) {
        try PathSafety.validateDelete("/")
    }
    try expectThrows(ConnectorError.self) {
        try PathSafety.validateDelete("/userdata")
    }
    try PathSafety.validateDelete("/userdata/roms/gba")
}

func testUserdataMembership() throws {
    try expect(PathSafety.isInsideUserdata("/userdata"), "userdata root")
    try expect(PathSafety.isInsideUserdata("/userdata/roms"), "roms")
    try expect(!PathSafety.isInsideUserdata("/etc"), "etc is outside")
    try expect(PathSafety.isInsideShare("/media/SHARE/saves", roots: ["/media/SHARE"]), "external share")
}

func testIncludesCoreShortcuts() throws {
    let paths = Set(KnulliPaths.shortcuts.map(\.path))
    try expect(paths.contains(KnulliPaths.roms), "roms shortcut")
    try expect(paths.contains(KnulliPaths.bios), "bios shortcut")
    try expect(paths.contains(KnulliPaths.saves), "saves shortcut")
    try expect(KnulliPaths.roms.hasPrefix(KnulliPaths.userdata), "roms under userdata")
}
