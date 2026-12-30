import Foundation

public enum LicenseAcceptance {
    public static let version = "1.0-20261230"

    public static func supportDirectory(fileManager: FileManager = .default) throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let folder = base.appendingPathComponent("KnulliConnector", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    public static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent("license-acceptance.json")
    }

    public static func isAccepted(in directory: URL) -> Bool {
        guard let data = try? Data(contentsOf: fileURL(in: directory)),
              let record = try? JSONDecoder().decode(Record.self, from: data) else {
            return false
        }
        return record.version == version
    }

    public static func isAccepted(fileManager: FileManager = .default) -> Bool {
        guard let directory = try? supportDirectory(fileManager: fileManager) else { return false }
        return isAccepted(in: directory)
    }

    public static func accept(in directory: URL, fileManager: FileManager = .default) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Record(version: version))
        try data.write(to: fileURL(in: directory), options: .atomic)
    }

    public static func accept(fileManager: FileManager = .default) throws {
        try accept(in: try supportDirectory(fileManager: fileManager), fileManager: fileManager)
    }

    private struct Record: Codable {
        var version: String
    }
}
