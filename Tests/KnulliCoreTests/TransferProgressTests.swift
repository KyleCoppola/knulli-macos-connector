import Foundation
import KnulliCore

func testParsesBracketPercentProgress() throws {
    let progress = AdbParser.parseProgressLine("[ 42%] /fixtures/mac/ROMs/Sample Player.gba")
    try expect(progress != nil, "should parse bracket progress")
    try expectEqual(progress!.percent, 42)
    try expectEqual(progress!.fileName, "/fixtures/mac/ROMs/Sample Player.gba")
}

func testParsesCarriageReturnProgressChunks() throws {
    let chunk = "\r[  5%] game.iso\r[  6%] game.iso\r[ 51%] game.iso"
    let items = AdbParser.parseProgressChunk(chunk)
    try expectEqual(items.map(\.percent), [5, 6, 51])
    try expectEqual(items.last?.fileName, "game.iso")
}

func testParsesColonPercentProgress() throws {
    let progress = AdbParser.parseProgressLine("[====] sample.bin: 88%")
    try expectEqual(progress?.percent, 88)
    try expectEqual(progress?.fileName, "sample.bin")
}

func testTrackerMapsPercentOntoKnownFileSize() throws {
    var tracker = TransferProgressTracker(
        totalBytes: 1000,
        filesTotal: 1,
        fileSizes: ["game.iso": 1000]
    )
    tracker.apply(TransferProgress(percent: 40, fileName: "game.iso"))
    try expectEqual(tracker.bytesTransferred, 400)
    tracker.apply(TransferProgress(percent: 90, fileName: "game.iso"))
    try expectEqual(tracker.bytesTransferred, 900)
}

func testTrackerAccumulatesWhenSwitchingFiles() throws {
    var tracker = TransferProgressTracker(
        totalBytes: 1500,
        filesTotal: 2,
        fileSizes: ["a.bin": 1000, "b.bin": 500]
    )
    tracker.apply(TransferProgress(percent: 50, fileName: "a.bin"))
    try expectEqual(tracker.bytesTransferred, 500)
    tracker.apply(TransferProgress(percent: 50, fileName: "b.bin"))
    try expectEqual(tracker.bytesTransferred, 1250)
}

func testObservedBytesNeverMoveBackwards() throws {
    var tracker = TransferProgressTracker(totalBytes: 800, filesTotal: 1)
    tracker.apply(TransferProgress(percent: 50, fileName: "save.dat"))
    let afterPercent = tracker.bytesTransferred
    tracker.applyObservedBytes(100)
    try expectEqual(tracker.bytesTransferred, afterPercent)
    tracker.applyObservedBytes(720)
    try expectEqual(tracker.bytesTransferred, 720)
}

func testTransferMathEta() throws {
    try expectEqual(TransferMath.bytes(percent: 25, total: 800), 200)
    try expect(TransferMath.etaSeconds(remaining: 100, bytesPerSecond: 50) == 2, "eta should be 2s")
    try expectEqual(DurationFormat.eta(12), "~12s left")
    try expectEqual(DurationFormat.eta(75), "~1m 15s left")
}
