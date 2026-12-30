import Foundation

public struct AdbDevice: Identifiable, Equatable, Sendable {
    public var id: String { serial }
    public let serial: String
    public let state: AdbDeviceState
    public let product: String?
    public let model: String?
    public let usb: String?
    public let transportId: String?

    public init(
        serial: String,
        state: AdbDeviceState,
        product: String? = nil,
        model: String? = nil,
        usb: String? = nil,
        transportId: String? = nil
    ) {
        self.serial = serial
        self.state = state
        self.product = product
        self.model = model
        self.usb = usb
        self.transportId = transportId
    }

    public var isReady: Bool { state == .device }

    public var isNetwork: Bool {
        serial.contains(":") || serial.contains(".")
    }

    public var displayName: String {
        if Self.isLikelyKnulli(product: product, model: model) {
            return "KNULLI device"
        }
        if let model, !model.isEmpty {
            return model.replacingOccurrences(of: "_", with: " ")
        }
        if let product, !product.isEmpty {
            return product
        }
        return serial
    }

    public static func isLikelyKnulli(product: String?, model: String?) -> Bool {
        let haystack = [product, model].compactMap { $0?.lowercased() }.joined(separator: " ")
        if haystack.contains("batocera") { return true }
        if haystack.contains("knulli") { return true }
        if haystack.contains("nexus") { return true }
        return false
    }

    public static func pickPreferred(from devices: [AdbDevice]) -> AdbDevice? {
        let ready = devices.filter(\.isReady)
        let knulli = ready.filter { isLikelyKnulli(product: $0.product, model: $0.model) }
        let pool = knulli
        if let usb = pool.first(where: { !$0.isNetwork }) {
            return usb
        }
        return pool.first
    }
}

public enum AdbDeviceState: String, Equatable, Sendable {
    case device
    case offline
    case unauthorized
    case unknown

    public init(raw: String) {
        self = AdbDeviceState(rawValue: raw) ?? .unknown
    }
}

public struct FileEntry: Identifiable, Equatable, Sendable, Hashable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let size: Int64
    public let modified: Date?
    public let symlinkTarget: String?

    public init(
        name: String,
        path: String,
        isDirectory: Bool,
        isSymlink: Bool = false,
        size: Int64 = 0,
        modified: Date? = nil,
        symlinkTarget: String? = nil
    ) {
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.size = size
        self.modified = modified
        self.symlinkTarget = symlinkTarget
    }
}

public struct DiskUsage: Equatable, Sendable {
    public let filesystem: String
    public let sizeBytes: Int64
    public let usedBytes: Int64
    public let availableBytes: Int64
    public let capacityPercent: Int
    public let mountPoint: String

    public init(
        filesystem: String,
        sizeBytes: Int64,
        usedBytes: Int64,
        availableBytes: Int64,
        capacityPercent: Int,
        mountPoint: String
    ) {
        self.filesystem = filesystem
        self.sizeBytes = sizeBytes
        self.usedBytes = usedBytes
        self.availableBytes = availableBytes
        self.capacityPercent = capacityPercent
        self.mountPoint = mountPoint
    }
}

public struct DeviceInfo: Equatable, Sendable {
    public let serial: String
    public let board: String?
    public let version: String?
    public let hostname: String?
    public let disk: DiskUsage?

    public init(
        serial: String,
        board: String? = nil,
        version: String? = nil,
        hostname: String? = nil,
        disk: DiskUsage? = nil
    ) {
        self.serial = serial
        self.board = board
        self.version = version
        self.hostname = hostname
        self.disk = disk
    }

    public var friendlyBoard: String {
        guard let board, !board.isEmpty else { return "KNULLI" }
        let compact = board.replacingOccurrences(of: "-", with: "").uppercased()
        if compact.contains("RG34XX") { return "RG34XX" }
        return board.uppercased()
    }

    public var summary: String {
        var parts: [String] = [friendlyBoard]
        if let version, !version.isEmpty {
            parts.append(version)
        }
        return parts.joined(separator: " · ")
    }
}

public enum TransferKind: String, Equatable, Sendable {
    case push
    case pull
}

public struct TransferJob: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: TransferKind
    public let source: String
    public let destination: String
    public var status: TransferStatus
    public var bytesTransferred: Int64
    public var totalBytes: Int64?
    public var currentFile: String?
    public var filesCompleted: Int
    public var filesTotal: Int?
    public var bytesPerSecond: Double?
    public var startedAt: Date?

    public init(
        id: UUID = UUID(),
        kind: TransferKind,
        source: String,
        destination: String,
        status: TransferStatus = .queued,
        bytesTransferred: Int64 = 0,
        totalBytes: Int64? = nil,
        currentFile: String? = nil,
        filesCompleted: Int = 0,
        filesTotal: Int? = nil,
        bytesPerSecond: Double? = nil,
        startedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.source = source
        self.destination = destination
        self.status = status
        self.bytesTransferred = bytesTransferred
        self.totalBytes = totalBytes
        self.currentFile = currentFile
        self.filesCompleted = filesCompleted
        self.filesTotal = filesTotal
        self.bytesPerSecond = bytesPerSecond
        self.startedAt = startedAt
    }

    public var fraction: Double {
        if let totalBytes, totalBytes > 0 {
            return min(1, max(0, Double(bytesTransferred) / Double(totalBytes)))
        }
        return 0
    }

    public var percent: Int {
        Int((fraction * 100).rounded())
    }

    public var displayName: String {
        if let currentFile, !currentFile.isEmpty {
            return URL(fileURLWithPath: currentFile).lastPathComponent
        }
        return URL(fileURLWithPath: source).lastPathComponent
    }
}

public struct TransferProgress: Equatable, Sendable {
    public var percent: Int?
    public var fileName: String?
    public var bytes: Int64?
    public var filesCompleted: Int?

    public init(percent: Int? = nil, fileName: String? = nil, bytes: Int64? = nil, filesCompleted: Int? = nil) {
        self.percent = percent
        self.fileName = fileName
        self.bytes = bytes
        self.filesCompleted = filesCompleted
    }
}

public struct TransferProgressTracker: Equatable, Sendable {
    public var totalBytes: Int64
    public var filesTotal: Int
    public var fileSizes: [String: Int64]
    public var completedBytes: Int64 = 0
    public var currentFile: String?
    public var currentFileSize: Int64 = 0
    public var currentPercent: Int = 0
    public var filesCompleted: Int = 0
    public var bytesPerSecond: Double = 0
    private var lastSampleBytes: Int64 = 0
    private var lastSampleAt: Date?

    public init(totalBytes: Int64, filesTotal: Int, fileSizes: [String: Int64] = [:]) {
        self.totalBytes = max(0, totalBytes)
        self.filesTotal = max(0, filesTotal)
        self.fileSizes = fileSizes
    }

    public var bytesTransferred: Int64 {
        let current = TransferMath.bytes(percent: currentPercent, total: currentFileSize)
        let total = min(completedBytes, Int64.max - current) + current
        if totalBytes > 0 {
            return min(totalBytes, total)
        }
        return total
    }

    public mutating func apply(_ progress: TransferProgress, now: Date = Date()) {
        if let name = progress.fileName, !name.isEmpty {
            let normalized = URL(fileURLWithPath: name).lastPathComponent
            if currentFile != nil, currentFile != normalized, currentFile != name {
                completedBytes = min(completedBytes, Int64.max - currentFileSize) + currentFileSize
                filesCompleted += 1
            }
            currentFile = normalized
            if let size = TransferMath.size(for: name, in: fileSizes) {
                currentFileSize = size
            } else if currentFileSize == 0, filesTotal <= 1, totalBytes > 0 {
                currentFileSize = totalBytes
            }
        }
        if let percent = progress.percent {
            currentPercent = min(100, max(0, percent))
            if currentFileSize == 0, totalBytes > 0, filesTotal <= 1 {
                currentFileSize = totalBytes
            }
        }
        if let bytes = progress.bytes, bytes > bytesTransferred {
            if totalBytes > 0 {
                currentFileSize = totalBytes
                currentPercent = Int(min(100, Double(bytes) * 100 / Double(totalBytes)))
                completedBytes = 0
            } else {
                completedBytes = bytes
                currentFileSize = 0
                currentPercent = 0
            }
        }
        if let files = progress.filesCompleted {
            filesCompleted = max(filesCompleted, files)
        }
        sampleSpeed(now: now)
    }

    public mutating func applyObservedBytes(_ bytes: Int64, now: Date = Date()) {
        let clamped = max(0, bytes)
        if clamped > bytesTransferred {
            if totalBytes > 0 {
                currentFileSize = totalBytes
                completedBytes = 0
                currentPercent = Int(min(100, Double(clamped) * 100 / Double(totalBytes)))
            } else {
                completedBytes = clamped
            }
        }
        sampleSpeed(now: now)
    }

    private mutating func sampleSpeed(now: Date) {
        let transferred = bytesTransferred
        if let lastSampleAt {
            let elapsed = now.timeIntervalSince(lastSampleAt)
            if elapsed >= 0.25 {
                bytesPerSecond = max(0, Double(transferred - lastSampleBytes) / elapsed)
                lastSampleBytes = transferred
                self.lastSampleAt = now
            }
        } else {
            lastSampleBytes = transferred
            lastSampleAt = now
        }
    }
}

public enum TransferMath {
    public static func bytes(percent: Int, total: Int64) -> Int64 {
        guard total > 0 else { return 0 }
        let clamped = min(max(percent, 0), 100)
        return (total / 100) * Int64(clamped) + (total % 100) * Int64(clamped) / 100
    }

    public static func size(for progressName: String, in files: [String: Int64]) -> Int64? {
        if let size = files[progressName] { return size }
        let base = URL(fileURLWithPath: progressName).lastPathComponent
        if let size = files[base] { return size }
        return files.first(where: { progressName.hasSuffix($0.key) })?.value
    }

    public static func etaSeconds(remaining: Int64, bytesPerSecond: Double) -> TimeInterval? {
        guard remaining > 0, bytesPerSecond > 1 else { return nil }
        return Double(remaining) / bytesPerSecond
    }
}

public enum DurationFormat {
    public static func eta(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "" }
        guard let value = Int(exactly: seconds.rounded()) else { return "" }
        if value < 60 { return "~\(value)s left" }
        let minutes = value / 60
        let remain = value % 60
        if minutes < 60 { return "~\(minutes)m \(remain)s left" }
        return "~\(minutes / 60)h \(minutes % 60)m left"
    }
}

public enum TransferStatus: Equatable, Sendable {
    case queued
    case running
    case succeeded
    case failed(String)
}

public struct ProcessResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    public var combinedOutput: String {
        let out = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if out.isEmpty { return err }
        if err.isEmpty { return out }
        return out + "\n" + err
    }

    public var succeeded: Bool { exitCode == 0 }
}

public enum AdbLink {
    public static func isDeviceMissing(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return lowered.contains("not found")
            || lowered.contains("failed to get feature set")
            || lowered.contains("device offline")
            || lowered.contains("no devices/emulators")
    }
}

public enum ConnectorError: Error, Equatable, LocalizedError, Sendable {
    case adbNotFound
    case downloadFailed(String)
    case unpackFailed(String)
    case adbFailed(String)
    case noDevice
    case deviceNotReady(AdbDeviceState)
    case timeout
    case invalidPath(String)
    case protectedPath(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .adbNotFound:
            return "ADB is not installed yet."
        case let .downloadFailed(detail):
            return "Could not download Android platform-tools: \(detail)"
        case let .unpackFailed(detail):
            return "Could not unpack platform-tools: \(detail)"
        case let .adbFailed(detail):
            return detail
        case .noDevice:
            return "No KNULLI device is connected over USB."
        case let .deviceNotReady(state):
            return "Device is \(state.rawValue). Enable USB Mode → ADB on the handheld."
        case .timeout:
            return "ADB timed out listing files. The first sync after connect can be slow, especially on a second SD card. Try Sync now again, or include only Saves."
        case let .invalidPath(path):
            return "Invalid path: \(path)"
        case let .protectedPath(path):
            return "Protected path: \(path)"
        case .cancelled:
            return "Cancelled."
        }
    }
}

public enum ByteFormat {
    public static func string(from bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
