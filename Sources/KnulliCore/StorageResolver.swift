import Foundation

public struct SharePart: Equatable, Sendable {
    public var keyword: String
    public var uuid: String
    public var path: String?

    public init(keyword: String, uuid: String, path: String? = nil) {
        self.keyword = keyword
        self.uuid = uuid
        self.path = path
    }
}

public struct BootShareConfig: Equatable, Sendable {
    public var shareDevice: String
    public var shareUUID: String?
    public var parts: [SharePart]

    public init(shareDevice: String = "INTERNAL", shareUUID: String? = nil, parts: [SharePart] = []) {
        self.shareDevice = shareDevice
        self.shareUUID = shareUUID
        self.parts = parts
    }

    public var mode: ShareMode {
        let token = shareDevice.split(whereSeparator: \.isWhitespace).first.map(String.init)?.uppercased() ?? "INTERNAL"
        switch token {
        case "INTERNAL": return .internalShare
        case "ANYEXTERNAL": return .anyExternal
        case "DEVICES": return .devices
        case "DEV": return .dev
        case "RAM", "NETWORK": return .other
        default: return .named
        }
    }

    /// Single or dual SD comes from Knulli's `sharedevice` setting, not from which cards happen to be inserted.
    public var cardKind: String {
        switch mode {
        case .internalShare:
            return "Single SD card"
        case .other:
            return "Custom storage"
        case .anyExternal, .dev, .named, .devices:
            return "Dual SD cards"
        }
    }

    public var cardDetail: String {
        let setting = shareDevice.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .internalShare:
            return "Single SD card. Knulli storage is set to INTERNAL, so games and saves stay on the OS card."
        case .devices:
            return "Dual SD cards. Knulli storage is set to DEVICES, so folders are split across the cards."
        case .other:
            return "Knulli storage is set to \(setting)."
        case .anyExternal, .dev, .named:
            return "Dual SD cards. Knulli storage is set to \(setting), so games and saves stay on the second card."
        }
    }
}

public enum ShareMode: String, Equatable, Sendable {
    case internalShare
    case anyExternal
    case devices
    case dev
    case named
    case other
}

public struct StorageCandidate: Equatable, Sendable {
    public var path: String
    public var markers: Set<String>

    public init(path: String, markers: Set<String>) {
        self.path = path
        self.markers = markers
    }

    public var score: Int {
        var value = 0
        if markers.contains("saves+") { value += 12 } else if markers.contains("saves") { value += 3 }
        if markers.contains("roms+") { value += 10 } else if markers.contains("roms") { value += 3 }
        if markers.contains("bios+") { value += 4 } else if markers.contains("bios") { value += 1 }
        if markers.contains("system+") { value += 3 } else if markers.contains("system") { value += 1 }
        if markers.contains("screenshots+") { value += 2 }
        if path == KnulliPaths.userdata { value += 1 }
        return value
    }

    public var hasGameData: Bool {
        markers.contains("saves+") || markers.contains("roms+")
    }
}

public struct StorageLayout: Equatable, Sendable {
    public var shareDevice: String
    public var shareRoot: String
    public var label: String
    public var folderRoots: [String: String]

    public init(
        shareDevice: String = "INTERNAL",
        shareRoot: String = KnulliPaths.userdata,
        label: String = "Internal SHARE",
        folderRoots: [String: String] = [:]
    ) {
        self.shareDevice = shareDevice
        self.shareRoot = shareRoot
        self.label = label
        self.folderRoots = folderRoots
    }

    public static let userdataDefault = StorageLayout()

    public var cardKind: String { BootShareConfig(shareDevice: shareDevice).cardKind }
    public var cardDetail: String { BootShareConfig(shareDevice: shareDevice).cardDetail }

    public func path(for folder: String) -> String {
        if let override = folderRoots[folder] {
            return RemotePath.normalize(override)
        }
        return RemotePath.join(shareRoot, folder)
    }

    public func resolve(_ storedPath: String) -> String {
        relocate(storedPath)
    }

    public func relocate(_ path: String) -> String {
        let normalized = RemotePath.normalize(path)
        if normalized == KnulliPaths.userdata || normalized == shareRoot {
            return shareRoot
        }
        let rest: String?
        if normalized.hasPrefix(KnulliPaths.userdata + "/") {
            rest = String(normalized.dropFirst(KnulliPaths.userdata.count + 1))
        } else if shareRoot != "/", normalized.hasPrefix(shareRoot + "/") {
            rest = String(normalized.dropFirst(shareRoot.count + 1))
        } else {
            rest = nil
        }
        guard let rest, !rest.isEmpty else { return relocateMediaAlias(normalized) }
        let parts = rest.split(separator: "/").map(String.init)
        guard let first = parts.first else { return shareRoot }
        let folderBase = KnulliPaths.folderNames.contains(first) ? self.path(for: first) : RemotePath.join(shareRoot, first)
        if parts.count == 1 { return folderBase }
        return RemotePath.join(folderBase, parts.dropFirst().joined(separator: "/"))
    }

    /// `/media/ROMS/screenshots` and `/userdata/screenshots` are the same folder when
    /// the share moves. Leaving both selected made each sync append another
    /// `screenshots` directory under the backup.
    private func relocateMediaAlias(_ normalized: String) -> String {
        let parts = normalized.split(separator: "/").map(String.init)
        guard parts.count >= 3, parts[0] == "media", KnulliPaths.folderNames.contains(parts[2]) else {
            return normalized
        }
        let base = path(for: parts[2])
        let tail = parts.dropFirst(3).joined(separator: "/")
        return tail.isEmpty ? base : RemotePath.join(base, tail)
    }

    public func remap(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for path in paths {
            let mapped = relocate(path)
            if seen.insert(mapped).inserted {
                result.append(mapped)
            }
        }
        return result
    }

    public var shortcuts: [KnulliPaths.Shortcut] {
        KnulliPaths.shortcuts(shareRoot: shareRoot, folderRoots: folderRoots)
    }

    public func allowsMutation(_ path: String) -> Bool {
        let roots = [shareRoot] + Array(folderRoots.values)
        return !roots.contains(path) && PathSafety.isInsideShare(path, roots: roots)
            && (try? PathSafety.validateWrite(path)) != nil
    }

    public var savesPath: String { path(for: "saves") }
}

public enum StorageResolver {
    public static let probeScript = """
echo '===BOOT==='
for f in /boot/batocera-boot.conf /boot/boot/batocera-boot.conf; do
  if [ -f "$f" ]; then echo "FILE $f"; cat "$f"; break; fi
done
echo '===MOUNTS==='
cat /proc/mounts
echo '===BLKID==='
blkid 2>/dev/null
echo '===CANDIDATES==='
for d in /userdata /media/* /mnt/*; do
  [ -d "$d" ] || continue
  markers=""
  for n in roms saves bios system screenshots themes music cheats decorations SHARE; do
    if [ -d "$d/$n" ]; then
      markers="$markers $n"
      if find "$d/$n" -mindepth 1 -type f -print -quit 2>/dev/null | grep -q .; then
        markers="$markers ${n}+"
      fi
    fi
  done
  echo "CAND|$d|$markers"
done
"""

    private static let keywordFolders: [String: String] = [
        "ROMS": "roms",
        "SAVES": "saves",
        "BIOS": "bios",
        "MUSIC": "music",
        "THEMES": "themes",
        "SCREENSHOTS": "screenshots",
        "CHEATS": "cheats",
        "DECORATIONS": "decorations",
        "OVERLAYS": "decorations",
        "SYSTEM": "system",
    ]

    public static func parseBootConf(_ text: String) -> BootShareConfig {
        var device = "INTERNAL"
        var uuid: String?
        var parts: [SharePart] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let stripped = line.hasPrefix(";") ? String(line.dropFirst()) : line
            let pair = stripped.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard pair.count == 2 else { continue }
            let key = pair[0].lowercased()
            let value = pair[1]
            if key == "sharedevice" {
                let tokens = value.split(whereSeparator: \.isWhitespace).map(String.init)
                if tokens.first?.uppercased() == "DEV", tokens.count >= 2 {
                    device = "DEV"
                    uuid = tokens[1]
                } else {
                    device = value
                    uuid = nil
                }
            } else if key.hasPrefix("sharedevice_part") {
                if let part = parseSharePart(value) {
                    parts.append(part)
                }
            }
        }
        return BootShareConfig(shareDevice: device, shareUUID: uuid, parts: parts)
    }

    public static func parseSharePart(_ value: String) -> SharePart? {
        let pieces = value.split(separator: "@", maxSplits: 1).map(String.init)
        guard pieces.count == 2 else { return nil }
        let keyword = pieces[0].trimmingCharacters(in: .whitespaces).uppercased()
        let rest = pieces[1]
        let uuidAndPath = rest.split(separator: ":", maxSplits: 1).map(String.init)
        guard let first = uuidAndPath.first else { return nil }
        let uuid = first.trimmingCharacters(in: .whitespaces)
        let path = uuidAndPath.count == 2 ? uuidAndPath[1] : nil
        guard !keyword.isEmpty, !uuid.isEmpty else { return nil }
        return SharePart(keyword: keyword, uuid: uuid, path: path)
    }

    public static func parseProbe(_ text: String) -> (
        boot: BootShareConfig,
        candidates: [StorageCandidate],
        mounts: [String: [String]],
        labels: [String: [String]],
        uuids: [String: String]
    ) {
        var bootText = ""
        var candidateLines: [String] = []
        var mountText = ""
        var blkidText = ""
        var section = ""
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(raw)
            if line.hasPrefix("===") {
                section = line.replacingOccurrences(of: "=", with: "").trimmingCharacters(in: .whitespaces)
                continue
            }
            switch section {
            case "BOOT":
                bootText += line + "\n"
            case "MOUNTS":
                mountText += line + "\n"
            case "BLKID":
                blkidText += line + "\n"
            case "CANDIDATES":
                candidateLines.append(line)
            default:
                break
            }
        }
        return (
            parseBootConf(bootText),
            candidateLines.compactMap(parseCandidateLine),
            parseMounts(mountText),
            parseBlkidLabels(blkidText),
            parseBlkidUUIDs(blkidText)
        )
    }

    public static func resolve(probe text: String) -> StorageLayout {
        let parsed = parseProbe(text)
        return resolve(
            boot: parsed.boot,
            candidates: parsed.candidates,
            mounts: parsed.mounts,
            labels: parsed.labels,
            uuids: parsed.uuids
        )
    }

    public static func resolve(
        boot: BootShareConfig,
        candidates: [StorageCandidate],
        mounts: [String: [String]],
        labels: [String: [String]],
        uuids: [String: String]
    ) -> StorageLayout {
        let userdata = candidates.first(where: { $0.path == KnulliPaths.userdata })
        let externals = candidates.filter { $0.path != KnulliPaths.userdata }
        let bestExternal = externals.max(by: { $0.score < $1.score })
        let bestOverall = candidates.max(by: { $0.score < $1.score })

        var shareRoot = KnulliPaths.userdata
        switch boot.mode {
        case .devices:
            if let share = boot.parts.first(where: { $0.keyword == "SHARE" }),
               let mount = mount(forUUID: share.uuid, mounts: mounts, uuids: uuids) {
                shareRoot = joinOptional(mount, share.path)
            } else if let best = bestOverall, best.hasGameData {
                shareRoot = best.path
            }
        case .dev:
            if let uuid = boot.shareUUID, let mount = mount(forUUID: uuid, mounts: mounts, uuids: uuids) {
                shareRoot = mount
            } else if let best = bestExternal, best.score > (userdata?.score ?? 0) {
                shareRoot = best.path
            }
        case .anyExternal, .named:
            if boot.mode == .named,
               let named = matchNamedDevice(boot.shareDevice, labels: labels, mounts: mounts, candidates: candidates) {
                shareRoot = named
            } else if let userdata, userdata.hasGameData {
                shareRoot = userdata.path
            } else if let best = bestExternal, best.score > 0 {
                shareRoot = best.path
            } else if let userdata {
                shareRoot = userdata.path
            }
        case .internalShare, .other:
            if let userdata, userdata.hasGameData {
                shareRoot = userdata.path
            } else if let best = bestExternal, best.hasGameData, best.score > (userdata?.score ?? 0) {
                // ADB often still sees the unused internal SHARE while KNULLI is using SD2.
                shareRoot = best.path
            } else if let userdata {
                shareRoot = userdata.path
            } else if let best = bestOverall {
                shareRoot = best.path
            }
        }

        var folderRoots: [String: String] = [:]
        for part in boot.parts {
            guard let folder = keywordFolders[part.keyword] else { continue }
            if let mount = mount(forUUID: part.uuid, mounts: mounts, uuids: uuids) {
                folderRoots[folder] = joinOptional(mount, part.path)
            }
        }

        return StorageLayout(
            shareDevice: boot.shareDevice,
            shareRoot: shareRoot,
            label: label(for: boot, shareRoot: shareRoot),
            folderRoots: folderRoots
        )
    }

    public static func parseCandidateLine(_ line: String) -> StorageCandidate? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("CAND|") else { return nil }
        let parts = trimmed.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2 else { return nil }
        let path = parts[1].trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else { return nil }
        let markers = parts.count == 3
            ? Set(parts[2].split(whereSeparator: \.isWhitespace).map(String.init).filter { !$0.isEmpty })
            : []
        return StorageCandidate(path: path, markers: markers)
    }

    private static func parseMounts(_ text: String) -> [String: [String]] {
        var map: [String: [String]] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let parts = String(raw).split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count >= 2 else { continue }
            let device = unescapeMount(parts[0])
            let mountPoint = unescapeMount(parts[1])
            if !map[device, default: []].contains(mountPoint) {
                map[device, default: []].append(mountPoint)
            }
            if let last = device.split(separator: "/").last {
                let key = String(last)
                if !map[key, default: []].contains(mountPoint) {
                    map[key, default: []].append(mountPoint)
                }
            }
        }
        return map
    }

    private static func parseBlkidUUIDs(_ text: String) -> [String: String] {
        var map: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            guard let device = line.split(separator: ":", maxSplits: 1).first else { continue }
            if let uuid = field(named: "UUID", in: line) ?? field(named: "UUID_SUB", in: line) {
                map[uuid.lowercased()] = String(device)
                map[uuid.uppercased()] = String(device)
            }
        }
        return map
    }

    private static func parseBlkidLabels(_ text: String) -> [String: [String]] {
        var map: [String: [String]] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            guard let device = line.split(separator: ":", maxSplits: 1).first else { continue }
            if let label = field(named: "LABEL", in: line) {
                map[label.lowercased(), default: []].append(String(device))
            }
        }
        return map
    }

    private static func field(named name: String, in line: String) -> String? {
        let pattern = "\(name)=\"([^\"]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = line as NSString
        guard let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2
        else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private static func mount(forUUID uuid: String, mounts: [String: [String]], uuids: [String: String]) -> String? {
        if let device = uuids[uuid] ?? uuids[uuid.lowercased()] ?? uuids[uuid.uppercased()] {
            if let chosen = preferredMount(mounts[device] ?? []) { return chosen }
            if let last = device.split(separator: "/").last, let chosen = preferredMount(mounts[String(last)] ?? []) {
                return chosen
            }
        }
        return nil
    }

    private static func preferredMount(_ mounts: [String]) -> String? {
        if mounts.contains(KnulliPaths.userdata) { return KnulliPaths.userdata }
        if let media = mounts.first(where: {
            $0.hasPrefix("/media/") && !$0.hasSuffix("/SHARE") && !$0.hasSuffix("/BATOCERA")
        }) {
            return media
        }
        return mounts.first { $0.hasPrefix("/media/") } ?? mounts.first
    }

    private static func matchNamedDevice(
        _ name: String,
        labels: [String: [String]],
        mounts: [String: [String]],
        candidates: [StorageCandidate]
    ) -> String? {
        let lowered = name.lowercased()
        var matches: [String] = []
        for (label, devices) in labels where lowered.contains(label) {
            for device in devices {
                if let chosen = preferredMount(mounts[device] ?? []) {
                    matches.append(chosen)
                }
            }
        }
        let scored = matches.compactMap { mount in
            candidates.first(where: { $0.path == mount })
        }
        if let best = scored.max(by: { $0.score < $1.score }) {
            return best.path
        }
        return matches.first
    }

    private static func joinOptional(_ base: String, _ extra: String?) -> String {
        guard let extra, !extra.isEmpty else { return RemotePath.normalize(base) }
        let relative = extra.hasPrefix("/") ? String(extra.dropFirst()) : extra
        return RemotePath.join(base, relative)
    }

    private static func unescapeMount(_ value: String) -> String {
        value.replacingOccurrences(of: "\\040", with: " ")
    }

    private static func label(for boot: BootShareConfig, shareRoot: String) -> String {
        let location = shareRoot == KnulliPaths.userdata ? "Internal SHARE" : shareRoot
        switch boot.mode {
        case .internalShare:
            return shareRoot == KnulliPaths.userdata ? "Internal SHARE" : "KNULLI storage · \(shareRoot)"
        case .anyExternal:
            return "External storage · \(shareRoot)"
        case .dev:
            return "Selected disk · \(shareRoot)"
        case .devices:
            return "Split storage · \(shareRoot)"
        case .named:
            return "\(boot.shareDevice) · \(shareRoot)"
        case .other:
            return location
        }
    }
}
