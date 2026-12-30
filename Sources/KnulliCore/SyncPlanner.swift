import Foundation

public struct SyncFileMeta: Equatable, Sendable, Hashable {
    public let relativePath: String
    public let size: Int64
    public let modified: Date

    public init(relativePath: String, size: Int64, modified: Date) {
        self.relativePath = relativePath
        self.size = size
        self.modified = modified
    }
}

public struct SyncPair: Equatable, Sendable {
    public let relativePath: String
    public let local: SyncFileMeta?
    public let remote: SyncFileMeta?

    public init(relativePath: String, local: SyncFileMeta?, remote: SyncFileMeta?) {
        self.relativePath = relativePath
        self.local = local
        self.remote = remote
    }
}

public enum SyncDirection: String, Equatable, Sendable {
    case toMac
    case toDevice
}

public enum SyncReason: String, Equatable, Sendable {
    case missingOnMac
    case missingOnDevice
    case remoteNewer
    case localNewer
    case unchanged
}

public struct SyncAction: Equatable, Sendable, Identifiable {
    public var id: String { relativePath + direction.rawValue }
    public let relativePath: String
    public let direction: SyncDirection
    public let reason: SyncReason
    public let bytes: Int64

    public init(relativePath: String, direction: SyncDirection, reason: SyncReason, bytes: Int64) {
        self.relativePath = relativePath
        self.direction = direction
        self.reason = reason
        self.bytes = bytes
    }
}

public struct SyncPlan: Equatable, Sendable {
    public let actions: [SyncAction]
    public let skippedUnchanged: Int

    public init(actions: [SyncAction], skippedUnchanged: Int) {
        self.actions = actions
        self.skippedUnchanged = skippedUnchanged
    }

    public var toMacCount: Int { actions.filter { $0.direction == .toMac }.count }
    public var toDeviceCount: Int { actions.filter { $0.direction == .toDevice }.count }
}

public struct SyncLedgerEntry: Equatable, Codable, Sendable {
    public var localSize: Int64
    public var localModified: TimeInterval
    public var remoteSize: Int64
    public var remoteModified: TimeInterval

    public init(localSize: Int64, localModified: TimeInterval, remoteSize: Int64, remoteModified: TimeInterval) {
        self.localSize = localSize
        self.localModified = localModified
        self.remoteSize = remoteSize
        self.remoteModified = remoteModified
    }

    public init(local: SyncFileMeta, remote: SyncFileMeta) {
        self.init(
            localSize: local.size,
            localModified: local.modified.timeIntervalSince1970,
            remoteSize: remote.size,
            remoteModified: remote.modified.timeIntervalSince1970
        )
    }
}

public enum SyncPlanner {
    public static let defaultSkew: TimeInterval = 2

    public static func syncKey(_ relativePath: String) -> String {
        relativePath.precomposedStringWithCanonicalMapping
    }

    public static func shouldIgnore(_ relativePath: String) -> Bool {
        let parts = relativePath.split(separator: "/")
        // The share can contain SSH host keys and old helper state. Never replicate those during sync.
        if parts.contains(where: { $0.hasPrefix(".") || ["ssh", "knulli-connector", "authorized_keys"].contains($0.lowercased()) }) { return true }
        let name = parts.last.map(String.init) ?? relativePath
        if name.hasPrefix(".") { return true }
        if name == "Thumbs.db" { return true }
        if name.hasPrefix("._") { return true }
        return false
    }

    public static func validateInventory(_ files: [SyncFileMeta]) throws {
        var names = Set<String>()
        for file in files {
            let key = syncKey(file.relativePath).lowercased()
            guard names.insert(key).inserted else {
                throw ConnectorError.adbFailed("Two names may collide on the destination disk. Resolve the duplicate names before syncing.")
            }
        }
    }

    public static func permitsCopy(_ pair: SyncPair, allowReplacements: Bool) -> Bool {
        guard let local = pair.local, let remote = pair.remote else { return true }
        return allowReplacements && abs(local.modified.timeIntervalSince(remote.modified)) > defaultSkew
    }

    public static func pairs(local: [SyncFileMeta], remote: [SyncFileMeta]) -> [SyncPair] {
        var map: [String: (SyncFileMeta?, SyncFileMeta?, String)] = [:]
        for item in local {
            let key = syncKey(item.relativePath)
            if shouldIgnore(key) { continue }
            map[key] = (item, nil, item.relativePath)
        }
        for item in remote {
            let key = syncKey(item.relativePath)
            if shouldIgnore(key) { continue }
            let existing = map[key]
            map[key] = (existing?.0, item, item.relativePath)
        }
        return map.keys.sorted().map { key in
            let entry = map[key]
            return SyncPair(relativePath: entry?.2 ?? key, local: entry?.0, remote: entry?.1)
        }
    }

    public static func plan(
        pairs: [SyncPair],
        clockSkew: TimeInterval = defaultSkew,
        ledger: [String: SyncLedgerEntry] = [:]
    ) -> SyncPlan {
        var actions: [SyncAction] = []
        var skipped = 0
        for pair in pairs {
            switch decide(pair, clockSkew: clockSkew, ledger: ledger[syncKey(pair.relativePath)]) {
            case .unchanged:
                skipped += 1
            case let .copy(direction, reason, bytes):
                actions.append(
                    SyncAction(
                        relativePath: pair.relativePath,
                        direction: direction,
                        reason: reason,
                        bytes: bytes
                    )
                )
            }
        }
        return SyncPlan(actions: actions, skippedUnchanged: skipped)
    }

    public static func decide(
        _ pair: SyncPair,
        clockSkew: TimeInterval = defaultSkew,
        ledger: SyncLedgerEntry? = nil
    ) -> Decision {
        switch (pair.local, pair.remote) {
        case (nil, nil):
            return .unchanged
        case (nil, let remote?):
            return .copy(direction: .toMac, reason: .missingOnMac, bytes: remote.size)
        case (let local?, nil):
            return .copy(direction: .toDevice, reason: .missingOnDevice, bytes: local.size)
        case let (local?, remote?):
            if isUnchanged(local: local, remote: remote, clockSkew: clockSkew) {
                return .unchanged
            }
            if let ledger, matches(local, stampSize: ledger.localSize, stampModified: ledger.localModified, clockSkew: clockSkew),
               matches(remote, stampSize: ledger.remoteSize, stampModified: ledger.remoteModified, clockSkew: clockSkew) {
                return .unchanged
            }
            let delta = local.modified.timeIntervalSince(remote.modified)
            if delta > clockSkew {
                return .copy(direction: .toDevice, reason: .localNewer, bytes: local.size)
            }
            if delta < -clockSkew {
                return .copy(direction: .toMac, reason: .remoteNewer, bytes: remote.size)
            }
            if local.size != remote.size {
                return local.size >= remote.size
                    ? .copy(direction: .toDevice, reason: .localNewer, bytes: local.size)
                    : .copy(direction: .toMac, reason: .remoteNewer, bytes: remote.size)
            }
            return .unchanged
        }
    }

    public static func sameSizeClockMismatch(_ pair: SyncPair, clockSkew: TimeInterval = defaultSkew) -> Bool {
        guard let local = pair.local, let remote = pair.remote else { return false }
        return local.size == remote.size && !isUnchanged(local: local, remote: remote, clockSkew: clockSkew)
    }

    public static func matches(
        _ file: SyncFileMeta,
        stampSize: Int64,
        stampModified: TimeInterval,
        clockSkew: TimeInterval = defaultSkew
    ) -> Bool {
        file.size == stampSize && abs(file.modified.timeIntervalSince1970 - stampModified) <= clockSkew
    }

    public static func isUnchanged(local: SyncFileMeta, remote: SyncFileMeta, clockSkew: TimeInterval = defaultSkew) -> Bool {
        if local.size != remote.size { return false }
        return abs(local.modified.timeIntervalSince(remote.modified)) <= clockSkew
    }

    public enum Decision: Equatable, Sendable {
        case unchanged
        case copy(direction: SyncDirection, reason: SyncReason, bytes: Int64)
    }
}

public enum SyncTrigger: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case manual
    case onConnect
    case onChange

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .manual: return "Manual only"
        case .onConnect: return "When the device connects"
        case .onChange: return "When either side changes"
        }
    }
}

public struct SyncSettings: Equatable, Codable, Sendable {
    public var macFolderPath: String
    public var includedDevicePaths: [String]
    public var trigger: SyncTrigger
    public var agentInstalled: Bool
    public var lastDeviceIP: String?
    public var lastSerial: String?
    public var preferNetwork: Bool
    public var allowReplacements: Bool?

    public init(
        macFolderPath: String = "",
        includedDevicePaths: [String] = [KnulliPaths.saves],
        trigger: SyncTrigger = .manual,
        agentInstalled: Bool = false,
        lastDeviceIP: String? = nil,
        lastSerial: String? = nil,
        preferNetwork: Bool = false
    ) {
        self.macFolderPath = macFolderPath
        self.includedDevicePaths = includedDevicePaths
        self.trigger = trigger
        self.agentInstalled = agentInstalled
        self.lastDeviceIP = lastDeviceIP
        self.lastSerial = lastSerial
        self.preferNetwork = preferNetwork
        self.allowReplacements = false
    }

    public func includes(_ path: String) -> Bool {
        includedDevicePaths.contains(path)
    }

    public var macFolderURL: URL? {
        let trimmed = macFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(fileURLWithPath: trimmed, isDirectory: true)
    }

    public func localRoot(for devicePath: String) -> URL? {
        guard let folder = macFolderURL else { return nil }
        let name = RemotePath.fileName(of: devicePath)
        return folder.appendingPathComponent(name, isDirectory: true)
    }
}

public struct SyncRunSummary: Equatable, Sendable {
    public var copiedToMac: Int
    public var copiedToDevice: Int
    public var skipped: Int
    public var failed: Int
    public var held = 0
    public var finishedAt: Date

    public init(copiedToMac: Int = 0, copiedToDevice: Int = 0, skipped: Int = 0, failed: Int = 0, finishedAt: Date = Date()) {
        self.copiedToMac = copiedToMac
        self.copiedToDevice = copiedToDevice
        self.skipped = skipped
        self.failed = failed
        self.finishedAt = finishedAt
    }

    public var label: String {
        "Mac \(copiedToMac) · device \(copiedToDevice) · skipped \(skipped)"
            + (held > 0 ? " · conflicts held \(held)" : "")
            + (failed > 0 ? " · failed \(failed)" : "")
    }
}

public enum SyncSelection {
    public struct Result: Equatable, Sendable {
        public var included: [String]
        public var hidden: [String]?

        public init(included: [String], hidden: [String]?) {
            self.included = included
            self.hidden = hidden
        }
    }

    /// User data is the whole share. Turning it on remembers the other folders and clears them.
    /// Turning it off puts that selection back.
    public static func toggle(
        path: String,
        shareRoot: String,
        included: [String],
        hidden: [String]?
    ) -> Result {
        let target = RemotePath.normalize(path)
        let share = RemotePath.normalize(shareRoot)
        let hasShare = included.contains { RemotePath.normalize($0) == share }
        if target == share {
            if hasShare {
                let restored = (hidden ?? included.filter { RemotePath.normalize($0) != share })
                    .filter { RemotePath.normalize($0) != share }
                return Result(included: restored, hidden: nil)
            }
            let stashed = included.filter { RemotePath.normalize($0) != share }
            return Result(included: [share], hidden: stashed)
        }
        if hasShare, hidden != nil {
            var restored = hidden!.filter { RemotePath.normalize($0) != share }
            if !restored.contains(where: { RemotePath.normalize($0) == target }) {
                restored.append(path)
            }
            return Result(included: restored, hidden: nil)
        }
        if included.contains(where: { RemotePath.normalize($0) == target }) {
            return Result(included: included.filter { RemotePath.normalize($0) != target }, hidden: hidden)
        }
        return Result(included: included + [path], hidden: hidden)
    }
}

public enum HiddenSelectionStore {
    public static func fileURL(fileManager: FileManager = .default) throws -> URL {
        try SyncSettingsStore.fileURL(fileManager: fileManager)
            .deletingLastPathComponent()
            .appendingPathComponent("sync-hidden-paths.json")
    }

    public static func load(fileManager: FileManager = .default) -> [String]? {
        guard let url = try? fileURL(fileManager: fileManager),
              let data = try? Data(contentsOf: url),
              let paths = try? JSONDecoder().decode([String].self, from: data)
        else {
            return nil
        }
        return paths
    }

    public static func save(_ paths: [String]?, fileManager: FileManager = .default) {
        guard let url = try? fileURL(fileManager: fileManager) else { return }
        if let paths, let data = try? JSONEncoder().encode(paths) {
            try? data.write(to: url, options: .atomic)
        } else if paths == nil {
            try? fileManager.removeItem(at: url)
        }
    }
}

public enum SyncSettingsStore {
    public static func fileURL(fileManager: FileManager = .default) throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let folder = base.appendingPathComponent("KnulliConnector", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("sync-settings.json")
    }

    public static func load(fileManager: FileManager = .default) -> SyncSettings {
        guard let url = try? fileURL(fileManager: fileManager),
              let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(SyncSettings.self, from: data)
        else {
            return SyncSettings()
        }
        var current = settings
        if current.allowReplacements == nil {
            // Existing prototype installations must opt in to automatic writes again.
            current.trigger = .manual
            current.allowReplacements = false
            current.preferNetwork = false
        }
        return current
    }

    public static func save(_ settings: SyncSettings, fileManager: FileManager = .default) {
        guard let url = try? fileURL(fileManager: fileManager),
              let data = try? JSONEncoder().encode(settings)
        else { return }
        try? data.write(to: url, options: .atomic)
    }
}

public struct SyncLedger: Equatable, Codable, Sendable {
    public var folders: [String: [String: SyncLedgerEntry]]

    public init(folders: [String: [String: SyncLedgerEntry]] = [:]) {
        self.folders = folders
    }
}

public enum SyncLedgerStore {
    public static func fileURL(fileManager: FileManager = .default) throws -> URL {
        try SyncSettingsStore.fileURL(fileManager: fileManager)
            .deletingLastPathComponent()
            .appendingPathComponent("sync-ledger.json")
    }

    public static func load(fileManager: FileManager = .default) -> SyncLedger {
        guard let url = try? fileURL(fileManager: fileManager),
              let data = try? Data(contentsOf: url),
              let ledger = try? JSONDecoder().decode(SyncLedger.self, from: data)
        else {
            return SyncLedger()
        }
        return ledger
    }

    public static func save(_ ledger: SyncLedger, fileManager: FileManager = .default) {
        guard let url = try? fileURL(fileManager: fileManager),
              let data = try? JSONEncoder().encode(ledger)
        else { return }
        try? data.write(to: url, options: .atomic)
    }
}
