import KnulliCore

func testFriendlyBoardNormalizesRg34xx() throws {
    let info = DeviceInfo(serial: "abc", board: "rg34xx", version: "Gladiator II")
    try expectEqual(info.friendlyBoard, "RG34XX")
    try expectEqual(info.summary, "RG34XX · Gladiator II")
}

func testFriendlyBoardFallback() throws {
    let info = DeviceInfo(serial: "abc")
    try expectEqual(info.friendlyBoard, "KNULLI")
}
