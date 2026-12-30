import Foundation

public enum FileNameRules {
    public static func problem(with name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) { return "Control characters are not allowed." }
        if trimmed.isEmpty {
            return "Enter a name."
        }
        if trimmed.contains("/") || trimmed.contains("\\") {
            return "A name can't include a slash."
        }
        if trimmed == "." || trimmed == ".." {
            return "That name can't be used."
        }
        return nil
    }
}

public enum PathSafety {
    public static let protectedExact: Set<String> = [
        "/",
        "/bin",
        "/boot",
        "/dev",
        "/etc",
        "/lib",
        "/proc",
        "/root",
        "/run",
        "/sbin",
        "/sys",
        "/tmp",
        "/usr",
        "/var",
        "/userdata",
        "/media",
        "/mnt",
    ]

    public static func isProtectedRemotePath(_ path: String) -> Bool {
        let normalized = RemotePath.normalize(path)
        let components = normalized.split(separator: "/")
        if protectedExact.contains(normalized) { return true }
        if components.first == "userdata" { return false }
        return !(components.count >= 3 && (components.first == "media" || components.first == "mnt"))
    }

    public static func validateWrite(_ path: String) throws {
        guard path == RemotePath.normalize(path), !isProtectedRemotePath(path),
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw ConnectorError.protectedPath(path)
        }
    }

    public static func noLinks(_ path: String) throws -> String {
        try validateWrite(path)
        var prefix = ""
        return path.split(separator: "/").map { component in
            prefix += "/" + component
            return "test ! -L " + RemotePath.quoteForShell(prefix) + " || exit 1"
        }.joined(separator: "\n")
    }

    public static func isInsideUserdata(_ path: String) -> Bool {
        isInsideShare(path, roots: [KnulliPaths.userdata])
    }

    public static func isInsideShare(_ path: String, roots: [String]) -> Bool {
        let normalized = RemotePath.normalize(path)
        return roots.contains { root in
            let base = RemotePath.normalize(root)
            return normalized == base || normalized.hasPrefix(base + "/")
        }
    }

    public static func validateDelete(_ path: String) throws {
        try validateWrite(path)
        if path.split(separator: "/").last == "system" {
            throw ConnectorError.protectedPath(path)
        }
    }
}
