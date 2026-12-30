import Foundation

public enum KnulliPaths {
    public static let userdata = "/userdata"
    public static let roms = "/userdata/roms"
    public static let bios = "/userdata/bios"
    public static let saves = "/userdata/saves"
    public static let screenshots = "/userdata/screenshots"
    public static let themes = "/userdata/themes"
    public static let music = "/userdata/music"
    public static let cheats = "/userdata/cheats"
    public static let decorations = "/userdata/decorations"
    public static let system = "/userdata/system"
    public static let folderNames: Set<String> = [
        "roms", "bios", "saves", "screenshots", "themes", "music", "cheats", "decorations", "system",
    ]

    public struct Shortcut: Equatable, Sendable, Identifiable {
        public var id: String { path }
        public let title: String
        public let path: String
        public let symbol: String
        public let removable: Bool

        public init(title: String, path: String, symbol: String, removable: Bool = false) {
            self.title = title
            self.path = path
            self.symbol = symbol
            self.removable = removable
        }
    }

    public static func shortcuts(shareRoot: String = userdata, folderRoots: [String: String] = [:]) -> [Shortcut] {
        func folder(_ name: String) -> String {
            folderRoots[name] ?? RemotePath.join(shareRoot, name)
        }
        return [
            Shortcut(title: "User data", path: shareRoot, symbol: "externaldrive"),
            Shortcut(title: "System", path: folder("system"), symbol: "gearshape"),
            Shortcut(title: "ROMs", path: folder("roms"), symbol: "gamecontroller"),
            Shortcut(title: "BIOS", path: folder("bios"), symbol: "cpu"),
            Shortcut(title: "Saves", path: folder("saves"), symbol: "square.and.arrow.down"),
            Shortcut(title: "Screenshots", path: folder("screenshots"), symbol: "camera"),
            Shortcut(title: "Themes", path: folder("themes"), symbol: "paintbrush"),
            Shortcut(title: "Music", path: folder("music"), symbol: "music.note"),
            Shortcut(title: "Cheats", path: folder("cheats"), symbol: "list.bullet.rectangle"),
            Shortcut(title: "Bezels", path: folder("decorations"), symbol: "rectangle.on.rectangle"),
        ]
    }

    public static var shortcuts: [Shortcut] { shortcuts() }
}

public enum RemotePath {
    public static func normalize(_ path: String) -> String {
        var parts: [String] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == ".." {
                _ = parts.popLast()
                continue
            }
            parts.append(String(part))
        }
        return "/" + parts.joined(separator: "/")
    }

    public static func join(_ parent: String, _ child: String) -> String {
        if child.hasPrefix("/") {
            return normalize(child)
        }
        let trimmedParent = parent.hasSuffix("/") ? String(parent.dropLast()) : parent
        return normalize("\(trimmedParent)/\(child)")
    }

    public static func parent(of path: String) -> String {
        let normalized = normalize(path)
        if normalized == "/" { return "/" }
        var parts = normalized.split(separator: "/", omittingEmptySubsequences: true)
        _ = parts.popLast()
        if parts.isEmpty { return "/" }
        return "/" + parts.joined(separator: "/")
    }

    public static func fileName(of path: String) -> String {
        let normalized = normalize(path)
        return normalized.split(separator: "/", omittingEmptySubsequences: true).last.map(String.init) ?? normalized
    }

    /// Path of a file inside `root`. A listing that names the folder again, or that
    /// arrives through another mount of the same folder, must not be appended under
    /// a backup directory that is already that folder. That is what turned
    /// `screenshots` into `screenshots/screenshots/screenshots`.
    public static func relative(under root: String, full path: String) -> String? {
        let rootNormalized = normalize(root)
        let fullNormalized = normalize(path)
        if fullNormalized == rootNormalized { return nil }
        let name = fileName(of: rootNormalized)
        let relative: String
        if fullNormalized.hasPrefix(rootNormalized + "/") {
            relative = String(fullNormalized.dropFirst(rootNormalized.count + 1))
        } else if KnulliPaths.folderNames.contains(name),
                  let range = fullNormalized.range(of: "/" + name + "/") {
            relative = String(fullNormalized[range.upperBound...])
        } else {
            return nil
        }
        if relative.isEmpty || echoesContainer(relative, containerName: name) { return nil }
        return relative
    }

    public static func echoesContainer(_ relativePath: String, containerName: String) -> Bool {
        guard !containerName.isEmpty, containerName != "/" else { return false }
        // A system may legitimately keep files in <system>/saves/. Only repeated roots are aliases.
        let parts = relativePath.split(separator: "/")
        return parts.first == Substring(containerName)
            || (parts.first == "userdata" && parts.dropFirst().first == Substring(containerName))
    }

    public static func quoteForShell(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
