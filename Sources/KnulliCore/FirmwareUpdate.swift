import Foundation

public struct PublishedAsset: Equatable, Sendable {
    public let releaseTag: String
    public let name: String
    public let downloadURL: URL
    public let byteSize: Int64

    public init(releaseTag: String, name: String, downloadURL: URL, byteSize: Int64) {
        self.releaseTag = releaseTag
        self.name = name
        self.downloadURL = downloadURL
        self.byteSize = byteSize
    }
}

public enum FirmwareChecksumKind: String, Equatable, Sendable {
    case sha256
    case md5
}

public struct FirmwareOffer: Equatable, Sendable {
    public let releaseTag: String
    public let assetName: String
    public let downloadURL: URL
    public let checksumURL: URL
    public let checksumKind: FirmwareChecksumKind
    public let byteSize: Int64
    public let versionStamp: Int

    public init(
        releaseTag: String,
        assetName: String,
        downloadURL: URL,
        checksumURL: URL,
        checksumKind: FirmwareChecksumKind,
        byteSize: Int64,
        versionStamp: Int
    ) {
        self.releaseTag = releaseTag
        self.assetName = assetName
        self.downloadURL = downloadURL
        self.checksumURL = checksumURL
        self.checksumKind = checksumKind
        self.byteSize = byteSize
        self.versionStamp = versionStamp
    }
}

public enum FirmwareUpdateDecision: Equatable, Sendable {
    case minor(FirmwareOffer, newerReflash: String?)
    case reflashOnly(release: String)
    case upToDate
    case unknownVersion
    case noPackage
}

public enum MajorUpdateGuide {
    public static let guide = URL(string: "https://knulli.org/guides/major-updates/")!

    public static let responsibility = """
    This app is not affiliated with Knulli and is not responsible for their release page or their major-update guide. Those pages are published by Knulli. You use this app at your own risk. If you open those links, or you reflash or install a major update, you do so at your own risk. Read them carefully, and back up with this app before you reflash.
    """

    public static func releasePage(tag: String) -> URL? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        guard !tag.isEmpty, tag.count <= 80, !tag.contains(".."),
              tag.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        return URL(string: "https://github.com/knulli-cfw/knulli-linux/releases/tag/\(tag)")
    }

    /// What to do by hand when Knulli ships a full image instead of a minor boot package.
    public static func advice(shareDevice: String) -> String {
        let setting = shareDevice.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = BootShareConfig(shareDevice: setting.isEmpty ? "INTERNAL" : setting)
        let body: String
        switch config.mode {
        case .internalShare:
            body = """
            This handheld is using a single SD card. Games, saves, BIOS, themes, and settings are on that OS card. Reflashing it replaces everything on the card. Back up your ROMs and the rest of the library with this app, then follow Knulli's guide. Do not reuse the old system folder or the old roms/ports folder with the new installation.
            """
        case .devices:
            body = """
            This handheld is using dual SD cards. Knulli storage is set to DEVICES, so userdata is split across the cards. Only the OS card needs to be reflashed. The games card stays. Before you set that card up with the new OS, rename or delete the system folder on SD 2 if it is there, and do the same with the ports folder inside roms. Do not reuse those old folders with the new installation. Leave the rest of the games card.
            """
        case .other:
            body = """
            Knulli storage is set to \(setting). Back up with this app before you reflash, and follow Knulli's guide for which card is the OS card. Do not reuse the old system folder or the old roms/ports folder with the new installation. If those folders are on a second card, rename or delete them there before the new OS uses that card.
            """
        case .anyExternal, .dev, .named:
            body = """
            This handheld is using dual SD cards. Knulli storage is set to \(setting), so userdata is on the second card. Only the OS card needs to be reflashed. The second card keeps the games and saves. Before you set that second card up with the new OS, rename or delete the system folder on it if it is there, and do the same with the ports folder inside roms. Do not reuse those old folders with the new installation. Leave the rest of that card.
            """
        }
        return responsibility + "\n\n" + body
    }
}

public enum FirmwareCatalog {
    public static let releaseListURLs = [
        URL(string: "https://api.github.com/repos/knulli-cfw/knulli-linux/releases?per_page=20")!,
        URL(string: "https://api.github.com/repos/knulli-cfw/distribution/releases?per_page=20")!,
    ]

    private static let variantSuffixes: Set<String> = ["sp", "h", "plus", "pro", "v", "2024"]
    private static let ignoredSingleTokens: Set<String> = [
        "h700", "h616", "a133", "rk3326", "rk3566", "rk3568", "sm8250", "sun50i", "knulli", "batocera",
    ]

    public static func publishedAssets(from data: Data) throws -> [PublishedAsset] {
        let releases = try JSONDecoder().decode([ReleaseDTO].self, from: data)
        return releases.flatMap { release in
            release.assets.compactMap { asset in
                guard let url = URL(string: asset.browser_download_url),
                      url.scheme == "https",
                      !asset.name.isEmpty else { return nil }
                return PublishedAsset(
                    releaseTag: release.tag_name,
                    name: asset.name,
                    downloadURL: url,
                    byteSize: asset.size
                )
            }
        }
    }

    public static func tokens(_ value: String) -> [String] {
        value.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !$0.isEmpty }
    }

    public static func matchesBoard(assetName: String, board: String) -> Bool {
        let asset = tokens(assetName)
        let wanted = tokens(board)
        guard !wanted.isEmpty, asset.count >= wanted.count else { return false }
        let last = asset.count - wanted.count
        for index in 0...last {
            guard Array(asset[index..<(index + wanted.count)]) == wanted else { continue }
            let next = index + wanted.count
            if next < asset.count, variantSuffixes.contains(asset[next]) {
                continue
            }
            return true
        }
        return false
    }

    public static func isBootPackage(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasSuffix(".sha256") || lower.hasSuffix(".md5") || lower.hasSuffix(".sig") { return false }
        if lower.contains(".img") || lower.hasSuffix(".7z") { return false }
        return lower.hasSuffix("_boot.tar.gz")
            || lower.hasSuffix("_boot.tar.xz")
            || lower.hasSuffix("_boot.tar")
            || lower.hasSuffix("boot.tar.gz")
            || lower.hasSuffix("boot.tar.xz")
            || lower.hasSuffix("boot.gz")
            || lower.hasSuffix("boot.xz")
    }

    public static func isFullImage(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasSuffix(".sha256") || lower.hasSuffix(".md5") || lower.hasSuffix(".sig") { return false }
        return lower.hasSuffix(".img.gz") || lower.hasSuffix(".img.xz") || lower.hasSuffix(".img") || lower.hasSuffix(".7z")
    }

    public static func versionStamp(_ text: String) -> Int? {
        var digits = ""
        var groups: [String] = []
        func finish() -> Int? {
            if groups.count == 2, digits.count == 2,
               groups[0].count == 4, groups[1].count == 2,
               groups[0].hasPrefix("20"),
               let value = Int(groups[0] + groups[1] + digits) {
                return value
            }
            if groups.isEmpty, digits.count == 8, digits.hasPrefix("20"), let value = Int(digits) {
                return value
            }
            return nil
        }
        for character in text + " " {
            if character.isNumber {
                digits.append(character)
            } else if (character == "/" || character == "-"), !digits.isEmpty, groups.count < 2 {
                groups.append(digits)
                digits = ""
            } else if let value = finish() {
                return value
            } else {
                digits = ""
                groups = []
            }
        }
        return nil
    }

    /// A release tag is often the day after the date written in `batocera.version`.
    public static func releaseIsNewer(asset: Int, installed: Int) -> Bool {
        guard let assetDate = utcDate(asset), let installedDate = utcDate(installed) else {
            return asset > installed
        }
        return assetDate.timeIntervalSince(installedDate) > 60 * 60 * 60
    }

    public static func digest(in text: String, hexLength: Int) -> String? {
        var run = ""
        for character in text + " " {
            if character.isHexDigit {
                run.append(character)
            } else if run.count == hexLength {
                return run.lowercased()
            } else {
                run = ""
            }
        }
        return nil
    }

    public static func decide(board: String, installedVersion: String, assets: [PublishedAsset]) -> FirmwareUpdateDecision {
        guard versionStamp(installedVersion) != nil else { return .unknownVersion }
        let ranked = boardCandidates(board).sorted { lhs, rhs in
            let left = tokens(lhs).count
            let right = tokens(rhs).count
            if left != right { return left > right }
            return lhs.count > rhs.count
        }
        for key in ranked {
            let subset = assets.filter { matchesBoard(assetName: $0.name, board: key) }
            guard subset.contains(where: { isBootPackage($0.name) || isFullImage($0.name) }) else { continue }
            return decide(matching: subset, installedVersion: installedVersion)
        }
        return .noPackage
    }

    public static func summary(_ decision: FirmwareUpdateDecision, installedVersion: String) -> String {
        switch decision {
        case let .minor(offer, newerReflash):
            var text = "Minor update \(offer.versionStamp) may match this handheld. Check the KNULLI release notes before updating."
            if let newerReflash {
                text += " A newer release (\(newerReflash)) needs a reflash and was not selected."
            }
            return text
        case let .reflashOnly(release):
            return "The newest Knulli for this handheld (\(release)) has to be reflashed onto the card. This update leaves the card as it is."
        case .upToDate:
            return "This handheld is already on the newest minor Knulli update (\(installedVersion))."
        case .unknownVersion:
            return "The installed Knulli version could not be read as a date, so the OS image was left alone."
        case .noPackage:
            return "No Knulli package matched this handheld."
        }
    }

    private static func decide(matching: [PublishedAsset], installedVersion: String) -> FirmwareUpdateDecision {
        guard let installed = versionStamp(installedVersion) else { return .unknownVersion }
        let boots = matching
            .filter { isBootPackage($0.name) }
            .sorted { (versionStamp($0.name) ?? 0) > (versionStamp($1.name) ?? 0) }
        for boot in boots {
            guard let stamp = versionStamp(boot.name), releaseIsNewer(asset: stamp, installed: installed) else { continue }
            guard let sidecar = checksum(for: boot, in: matching) else { continue }
            let reflash = newestImageStamp(in: matching).flatMap { image -> String? in
                releaseIsNewer(asset: image.stamp, installed: stamp) ? image.release : nil
            }
            return .minor(
                FirmwareOffer(
                    releaseTag: boot.releaseTag,
                    assetName: boot.name,
                    downloadURL: boot.downloadURL,
                    checksumURL: sidecar.url,
                    checksumKind: sidecar.kind,
                    byteSize: boot.byteSize,
                    versionStamp: stamp
                ),
                newerReflash: reflash
            )
        }
        if let image = newestImageStamp(in: matching), releaseIsNewer(asset: image.stamp, installed: installed) {
            return .reflashOnly(release: image.release)
        }
        return .upToDate
    }

    private static func newestImageStamp(in assets: [PublishedAsset]) -> (stamp: Int, release: String)? {
        assets
            .filter { isFullImage($0.name) }
            .compactMap { asset -> (stamp: Int, release: String)? in
                guard let stamp = versionStamp(asset.name) else { return nil }
                return (stamp, asset.releaseTag)
            }
            .max { $0.stamp < $1.stamp }
    }

    private static func checksum(for boot: PublishedAsset, in assets: [PublishedAsset]) -> (url: URL, kind: FirmwareChecksumKind)? {
        let sha = assets.first {
            $0.releaseTag == boot.releaseTag && $0.name == boot.name + ".sha256"
        }
        if let sha { return (sha.downloadURL, .sha256) }
        let md5 = assets.first {
            $0.releaseTag == boot.releaseTag && $0.name == boot.name + ".md5"
        }
        if let md5 { return (md5.downloadURL, .md5) }
        return nil
    }

    private static func boardCandidates(_ board: String) -> [String] {
        var keys = [board]
        for token in tokens(board) where token.count >= 5 && !ignoredSingleTokens.contains(token) {
            let hasLetter = token.contains { $0.isLetter }
            let hasDigit = token.contains { $0.isNumber }
            if hasLetter && hasDigit, tokens(board).last == token {
                keys.append(token)
            }
        }
        return keys
    }

    private static func utcDate(_ stamp: Int) -> Date? {
        let year = stamp / 10_000
        let month = (stamp / 100) % 100
        let day = stamp % 100
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }
}

private struct ReleaseDTO: Decodable {
    let tag_name: String
    let assets: [AssetDTO]
}

private struct AssetDTO: Decodable {
    let name: String
    let browser_download_url: String
    let size: Int64
}
