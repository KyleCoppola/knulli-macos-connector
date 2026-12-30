import Foundation

public struct MacFolderItem: Equatable, Codable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var path: String
    public var symbol: String

    public init(id: String = UUID().uuidString, title: String, path: String, symbol: String = "folder") {
        self.id = id
        self.title = title
        self.path = path
        self.symbol = symbol
    }
}

public struct MacFolderSettings: Equatable, Codable, Sendable {
    public var extra: [MacFolderItem]

    public init(extra: [MacFolderItem] = []) {
        self.extra = extra
    }
}

public enum MacFolderStore {
    public static func fileURL(fileManager: FileManager = .default) throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let folder = base.appendingPathComponent("KnulliConnector", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("mac-folders.json")
    }

    public static func load(fileManager: FileManager = .default) -> MacFolderSettings {
        guard let url = try? fileURL(fileManager: fileManager),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(MacFolderSettings.self, from: data)
        else {
            return MacFolderSettings()
        }
        return decoded
    }

    public static func save(_ settings: MacFolderSettings, fileManager: FileManager = .default) {
        guard let url = try? fileURL(fileManager: fileManager),
              let data = try? JSONEncoder().encode(settings)
        else { return }
        try? data.write(to: url, options: .atomic)
    }
}

public enum MacFolders {
    public static func builtIn(fileManager: FileManager = .default) -> [KnulliPaths.Shortcut] {
        let home = fileManager.homeDirectoryForCurrentUser
        return [
            KnulliPaths.Shortcut(title: "Home", path: home.path, symbol: "house"),
            KnulliPaths.Shortcut(title: "Downloads", path: home.appendingPathComponent("Downloads").path, symbol: "arrow.down.circle"),
            KnulliPaths.Shortcut(title: "Documents", path: home.appendingPathComponent("Documents").path, symbol: "doc"),
            KnulliPaths.Shortcut(title: "Desktop", path: home.appendingPathComponent("Desktop").path, symbol: "menubar.dock.rectangle"),
        ]
    }

    public static func shortcuts(
        extras: [MacFolderItem] = [],
        backupFolderPath: String? = nil,
        fileManager: FileManager = .default
    ) -> [KnulliPaths.Shortcut] {
        var items = builtIn(fileManager: fileManager)
        var seen = Set(items.map(\.path))
        for extra in extras {
            let path = (extra.path as NSString).standardizingPath
            if seen.insert(path).inserted {
                items.append(
                    KnulliPaths.Shortcut(
                        title: extra.title,
                        path: path,
                        symbol: extra.symbol,
                        removable: true
                    )
                )
            }
        }
        if let backup = backupFolderPath?.trimmingCharacters(in: .whitespacesAndNewlines), !backup.isEmpty {
            let path = (backup as NSString).standardizingPath
            if seen.insert(path).inserted {
                items.append(
                    KnulliPaths.Shortcut(
                        title: (path as NSString).lastPathComponent,
                        path: path,
                        symbol: "externaldrive.badge.timemachine",
                        removable: false
                    )
                )
            }
        }
        return items
    }

    public static func adding(_ settings: MacFolderSettings, url: URL, symbol: String = "folder") -> MacFolderSettings {
        let path = url.standardizedFileURL.path
        if settings.extra.contains(where: { ($0.path as NSString).standardizingPath == path }) {
            return settings
        }
        if builtIn().contains(where: { $0.path == path }) {
            return settings
        }
        var next = settings
        next.extra.append(
            MacFolderItem(title: url.lastPathComponent, path: path, symbol: symbol)
        )
        return next
    }

    public static func removing(_ settings: MacFolderSettings, path: String) -> MacFolderSettings {
        let normalized = (path as NSString).standardizingPath
        var next = settings
        next.extra.removeAll { ($0.path as NSString).standardizingPath == normalized }
        return next
    }
}
