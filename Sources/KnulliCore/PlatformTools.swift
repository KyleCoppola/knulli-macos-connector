import Foundation

public struct PlatformToolsLocation: Equatable, Sendable {
    public let adbURL: URL
    public let source: Source

    public enum Source: String, Equatable, Sendable {
        case bundled
        case homebrew
        case path
        case downloaded
    }
}

public protocol FileSysteming: Sendable {
    func fileExists(at url: URL) -> Bool
    func createDirectory(at url: URL) throws
    func applicationSupportDirectory() throws -> URL
}

public struct FoundationFileSystem: FileSysteming, @unchecked Sendable {
    public init() {}

    public func fileExists(at url: URL) -> Bool {
        FileManager.default.isExecutableFile(atPath: url.path) && !url.hasDirectoryPath
    }

    public func createDirectory(at url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    public func applicationSupportDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return base.appendingPathComponent("KnulliConnector", isDirectory: true)
    }
}

public struct PlatformTools: Sendable {
    public static let setupURL = URL(string: "https://developer.android.com/tools/releases/platform-tools")!
    private let fileSystem: FileSysteming
    private let extraSearchPaths: [URL]

    public init(fileSystem: FileSysteming = FoundationFileSystem(), extraSearchPaths: [URL] = []) {
        self.fileSystem = fileSystem
        self.extraSearchPaths = extraSearchPaths
    }

    public func locateExisting() throws -> PlatformToolsLocation? {
        let candidates: [(URL, PlatformToolsLocation.Source)] = try [
            (downloadedAdbURL(), .downloaded),
            (FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Android/sdk/platform-tools/adb"), .path),
            (URL(fileURLWithPath: "/opt/homebrew/bin/adb"), .homebrew),
            (URL(fileURLWithPath: "/usr/local/bin/adb"), .homebrew),
        ] + extraSearchPaths.map { ($0, .path) }

        for (url, source) in candidates {
            if fileSystem.fileExists(at: url) {
                return PlatformToolsLocation(adbURL: url, source: source)
            }
        }

        if let pathAdb = whichAdb() {
            return PlatformToolsLocation(adbURL: pathAdb, source: .path)
        }
        return nil
    }

    func downloadedAdbURL() throws -> URL {
        try fileSystem.applicationSupportDirectory()
            .appendingPathComponent("platform-tools", isDirectory: true)
            .appendingPathComponent("adb")
    }

    private func whichAdb() -> URL? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        process.arguments = ["adb"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let path = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let path, path.hasPrefix("/") else { return nil }
            return URL(fileURLWithPath: path)
        } catch {
            return nil
        }
    }
}
