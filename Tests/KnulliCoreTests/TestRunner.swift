import Foundation
import KnulliCore

enum Expectation: Error, CustomStringConvertible {
    case failed(String)

    var description: String {
        switch self {
        case let .failed(message):
            return message
        }
    }
}

struct SkipTest: Error {
    let reason: String
}

func expect(_ condition: Bool, _ message: String, file: String = #fileID, line: Int = #line) throws {
    if !condition {
        throw Expectation.failed("\(file):\(line) \(message)")
    }
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, file: String = #fileID, line: Int = #line) throws {
    if actual != expected {
        throw Expectation.failed("\(file):\(line) expected \(expected), got \(actual)")
    }
}

func expectThrows<E: Error>(_ type: E.Type, file: String = #fileID, line: Int = #line, _ body: () throws -> Void) throws {
    do {
        try body()
        throw Expectation.failed("\(file):\(line) expected \(type) to be thrown")
    } catch is E {
        return
    } catch let error as Expectation {
        throw error
    } catch {
        throw Expectation.failed("\(file):\(line) expected \(type), got \(error)")
    }
}

@main
enum ConnectorTestsMain {
    static func main() async {
        var failures = 0
        var skipped = 0
        let cases: [(String, () async throws -> Void)] = [
            ("NoClobberOrSelfPaste", testNoClobberOrSelfPaste),
            ("SavedSnapshotReplacement", testSavedSnapshotReplacement),
            ("NoTraversalOrLinkFollow", testNoTraversalOrLinkFollow),
            ("RestrictMutations", testRestrictMutations),
            ("ProtectedInventory", testProtectedInventory),
            ("PinnedKeyAndShellQuoting", testPinnedKeyAndShellQuoting),
            ("wifiTransientProbe", testWiFiTransientProbe),
            ("wifiNoReplay", testWiFiNeverRetriesTrustFailuresOrCommands),
            ("FailedInventoryCannotLookEmpty", testFailedInventoryCannotLookEmpty),
            ("InterruptedUpload", testInterruptedUpload),
            ("parseDevicesList", testParsesDevicesList),
            ("preferKnulliDevice", testPrefersKnulliWhenMultipleDevicesAreAttached),
            ("preferUsbOverWifi", testPrefersUsbOverWifiWhenBothAreKnulli),
            ("parseUnauthorizedAndOffline", testParsesUnauthorizedAndOffline),
            ("ignoreDaemonNoise", testIgnoresDaemonNoise),
            ("parseBusyboxListing", testParsesBusyboxListingWithSpacesAndSymlinks),
            ("parseToyboxIsoListing", testParsesToyboxIsoListingAndHumanSizes),
            ("parseQuotedLsNames", testParsesQuotedLsNamesWithSpaces),
            ("parseFindStatListing", testParsesFindStatListing),
            ("parseDf", testParsesDfKilobyteBlocks),
            ("parsePushSummary", testParsesPushSummary),
            ("parseBracketProgress", testParsesBracketPercentProgress),
            ("parseCRProgress", testParsesCarriageReturnProgressChunks),
            ("parseColonProgress", testParsesColonPercentProgress),
            ("trackerPercent", testTrackerMapsPercentOntoKnownFileSize),
            ("trackerMultiFile", testTrackerAccumulatesWhenSwitchingFiles),
            ("trackerObservedBytes", testObservedBytesNeverMoveBackwards),
            ("transferMathEta", testTransferMathEta),
            ("normalizePaths", testNormalizesDotsAndSlashes),
            ("joinAndParent", testJoinsAndParents),
            ("quoteForShell", testQuotesForShell),
            ("protectSystemPaths", testProtectsSystemPaths),
            ("userdataMembership", testUserdataMembership),
            ("coreShortcuts", testIncludesCoreShortcuts),
            ("friendlyBoard", testFriendlyBoardNormalizesRg34xx),
            ("friendlyBoardFallback", testFriendlyBoardFallback),
            ("listDevices", testListsDevicesThroughRunner),
            ("listRemoteQuotes", testListsRemoteDirectoryAndQuotesPaths),
            ("refuseProtectedDeletes", testRefusesProtectedDeletes),
            ("pushAlwaysCopies", testPushDoesNotSkipRequestedFiles),
            ("adbFailureMessage", testSurfacesAdbFailureMessage),
            ("locateDownloadedAdb", testLocatesDownloadedBinaryFirst),
            ("liveAdbVersion", testAdbVersionIfInstalled),
            ("liveDeviceProbe", testDeviceProbeIfAttached),
            ("liveSaveListing", testDeviceListsSaveFilesIfAttached),
            ("liveUSBDownload", testReadOnlyUSBDownload),
            ("liveWiFiReads", testReadOnlyWiFi),
            ("syncIgnoreDotfiles", testIgnoresDotfilesAndAppleDouble),
            ("syncSkipUnchanged", testSkipsUnchangedFiles),
            ("syncPreferDevice", testPrefersNewerDeviceSave),
            ("syncPreferMac", testPrefersNewerMacSave),
            ("syncUnionCopy", testCopiesMissingSidesWithoutDeleting),
            ("syncLedgerSkipsUnchangedClocks", testSkipsWhenLedgerShowsNeitherSideChanged),
            ("parseMd5SumListing", testParsesMd5SumListing),
            ("parseRecursiveStat", testParsesRecursiveStatAndIgnoresHidden),
            ("screenshotListingDoesNotNest", testScreenshotListingDoesNotNestTheBackupFolder),
            ("parseLanIP", testParsesLanIPv4),
            ("chooseWifiOnMacSubnet", testChoosesWifiOnTheMacSubnet),
            ("deviceToast", testDeviceToastUsesEmulationStationNotify),
            ("toastQueue", testUnseenSyncToastsCollapseToOne),
            ("osRestoreFolder", testOSRestoreUsesTheMacBackupFolder),
            ("minorBootPackage", testMinorUpdateSelectsTheMatchingBootPackage),
            ("majorUpdateGuide", testMajorUpdateGuideMatchesTheCardSetup),
            ("licenseAcceptance", testLicenseAcceptanceRemembersTheVersion),
            ("bootPackageJSON", testBootPackageJSON),
            ("usbStayAwake", testUSBStayAwakeAndFileProbe),
            ("folderAccess", testFolderAccessPromptIsForTheApp),
            ("syncLamp", testSyncLampCyclesKnownColorsThenFlashesGreen),
            ("sleepIsNotEmptyDevice", testSleepDoesNotLookLikeAnEmptyDevice),
            ("parseInternalBootConf", testParsesInternalBootConf),
            ("parseExternalDevicesBootConf", testParsesExternalAndDevicesBootConf),
            ("resolveDualSdEmptyInternal", testResolvesDualSdWhenUserdataIsEmptyInternal),
            ("keepUserdataWhenPopulated", testKeepsUserdataWhenItAlreadyHasGameData),
            ("resolveDevicesParts", testResolvesDevicesPartsOntoSeparateMounts),
            ("parseStorageProbeNamed", testParsesStorageProbeAndNamedDevice),
            ("preferUserdataForDevUuid", testPrefersUserdataWhenDevUuidIsMountedInSeveralPlaces),
            ("macFoldersBackupAndExtras", testMacFoldersIncludeBackupAndExtras),
            ("renameSelectionAndCards", testRenameSelectionCardSetupAndSystemFolder),
        ]

        for (name, body) in cases {
            do {
                try await body()
                print("ok   \(name)")
            } catch let skip as SkipTest {
                skipped += 1
                print("skip \(name) — \(skip.reason)")
            } catch {
                failures += 1
                print("FAIL \(name) — \(error)")
            }
        }

        let passed = cases.count - failures - skipped
        print("\n\(passed) passed, \(failures) failed, \(skipped) skipped")
        if failures > 0 {
            exit(1)
        }
    }
}
