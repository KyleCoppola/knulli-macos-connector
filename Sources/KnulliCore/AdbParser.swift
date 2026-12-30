import Foundation

public enum AdbParser {
    public static func parseDevices(_ output: String) -> [AdbDevice] {
        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        var devices: [AdbDevice] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.lowercased().hasPrefix("list of devices") { continue }
            if trimmed.hasPrefix("*") { continue }
            let parts = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count >= 2 else { continue }
            let serial = parts[0]
            let state = AdbDeviceState(raw: parts[1])
            var fields: [String: String] = [:]
            for token in parts.dropFirst(2) {
                let kv = token.split(separator: ":", maxSplits: 1).map(String.init)
                if kv.count == 2 {
                    fields[kv[0]] = kv[1]
                }
            }
            devices.append(
                AdbDevice(
                    serial: serial,
                    state: state,
                    product: fields["product"],
                    model: fields["model"],
                    usb: fields["usb"],
                    transportId: fields["transport_id"]
                )
            )
        }
        return devices
    }

    public static func parseLs(_ output: String, parentPath: String) -> [FileEntry] {
        var entries: [FileEntry] = []
        var seen = Set<String>()
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = stripAnsi(String(rawLine)).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.lowercased().hasPrefix("total ") { continue }
            guard let entry = parseLsLine(line, parentPath: parentPath) else { continue }
            if entry.name == "." || entry.name == ".." { continue }
            if seen.insert(entry.path).inserted {
                entries.append(entry)
            }
        }
        return sortEntries(entries)
    }

    public static func parseFindStat(_ output: String, parentPath: String) -> [FileEntry] {
        let parent = RemotePath.normalize(parentPath)
        var entries: [FileEntry] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.isEmpty { continue }
            let parts = line.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4 else { continue }
            let type = parts[0].lowercased()
            guard let size = Int64(parts[1]), size >= 0, let time = Double(parts[2]), time.isFinite else { continue }
            let modified = Date(timeIntervalSince1970: time)
            let full = RemotePath.normalize(parts[3])
            let name = RemotePath.fileName(of: full)
            if name == "." || name == ".." { continue }
            guard parts[3] == full, RemotePath.parent(of: full) == parent, full != parent,
                  FileNameRules.problem(with: name) == nil else { continue }
            let isDirectory = type.contains("directory")
            let isSymlink = type.contains("link") || type.contains("symlink")
            entries.append(
                FileEntry(
                    name: name,
                    path: full.hasPrefix("/") ? full : RemotePath.join(parent, name),
                    isDirectory: isDirectory || (isSymlink && shouldTreatSymlinkAsDirectory(name)),
                    isSymlink: isSymlink,
                    size: size,
                    modified: modified
                )
            )
        }
        return sortEntries(entries)
    }

    public static func parseLsLine(_ line: String, parentPath: String) -> FileEntry? {
        let stripped = stripAnsi(line).trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = stripped.split(omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace }).map(String.init)
        guard let perms = parts.first, let kind = perms.first, isPermissionToken(perms) else { return nil }
        guard parts.count >= 2 else { return nil }

        var size: Int64 = 0
        var modified: Date?
        var nameTokens: [String] = []

        if let dateIndex = parts.firstIndex(where: { isMonthToken($0) || isISODateToken($0) }), dateIndex >= 1 {
            size = parseListingSize(parts[dateIndex - 1]) ?? 0
            if isMonthToken(parts[dateIndex]), dateIndex + 2 < parts.count {
                modified = parseLsDate(month: parts[dateIndex], day: parts[dateIndex + 1], timeOrYear: parts[dateIndex + 2])
                nameTokens = Array(parts[(dateIndex + 3)...])
            } else {
                var skip = 1
                if dateIndex + 1 < parts.count, parts[dateIndex + 1].contains(":") {
                    modified = parseISODate(parts[dateIndex], time: parts[dateIndex + 1])
                    skip = 2
                } else {
                    modified = parseISODate(parts[dateIndex], time: "00:00")
                }
                let nameStart = dateIndex + skip
                if nameStart < parts.count {
                    nameTokens = Array(parts[nameStart...])
                }
            }
        } else {
            nameTokens = [parts[parts.count - 1]]
            if parts.count >= 3 {
                size = parseListingSize(parts[parts.count - 2]) ?? 0
            }
        }

        guard !nameTokens.isEmpty else { return nil }
        var nameField = nameTokens.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
        var symlinkTarget: String?
        if let range = nameField.range(of: " -> ") {
            symlinkTarget = String(nameField[range.upperBound...])
            nameField = String(nameField[..<range.lowerBound])
        }
        nameField = unquoteListingName(nameField)
        guard FileNameRules.problem(with: nameField) == nil else { return nil }

        let isSymlink = kind == "l"
        let isDirectory = kind == "d" || (isSymlink && (symlinkTarget?.hasSuffix("/") == true))
        return FileEntry(
            name: nameField,
            path: RemotePath.join(parentPath, nameField),
            isDirectory: isDirectory || (isSymlink && shouldTreatSymlinkAsDirectory(symlinkTarget)),
            isSymlink: isSymlink,
            size: size,
            modified: modified,
            symlinkTarget: symlinkTarget
        )
    }

    public static func parseDf(_ output: String, mountPoint: String = KnulliPaths.userdata) -> DiskUsage? {
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        for line in lines {
            if line.lowercased().hasPrefix("filesystem") { continue }
            if line.isEmpty { continue }
            let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count >= 6 else { continue }
            let mount = parts[parts.count - 1]
            if mount != mountPoint && !line.contains(mountPoint) {
                continue
            }
            let size = parseBlockCount(parts[1])
            let used = parseBlockCount(parts[2])
            let avail = parseBlockCount(parts[3])
            let percentToken = parts[4].replacingOccurrences(of: "%", with: "")
            let percent = Int(percentToken) ?? 0
            return DiskUsage(
                filesystem: parts[0],
                sizeBytes: size,
                usedBytes: used,
                availableBytes: avail,
                capacityPercent: percent,
                mountPoint: mount
            )
        }
        return nil
    }

    public static func parsePushSummary(_ output: String) -> (files: Int, bytes: Int64)? {
        // Example: "3 files pushed, 0 skipped. 18.2 MB/s (12345678 bytes in 0.650s)"
        let combined = output
        guard combined.contains("pushed") || combined.contains("pulled") else { return nil }
        var files = 1
        if let fileMatch = firstMatch(in: combined, pattern: #"(\d+)\s+file(?:s)?\s+(?:pushed|pulled)"#) {
            files = Int(fileMatch) ?? 1
        }
        var bytes: Int64 = 0
        if let byteMatch = firstMatch(in: combined, pattern: #"\((\d+)\s+bytes"#) {
            bytes = Int64(byteMatch) ?? 0
        }
        return (files, bytes)
    }

    public static func parseProgressChunk(_ chunk: String) -> [TransferProgress] {
        let normalized = chunk
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return normalized
            .split(whereSeparator: \.isNewline)
            .compactMap { parseProgressLine(String($0)) }
    }

    public static func parseRecursiveStat(_ output: String, root: String) -> [SyncFileMeta] {
        let rootNormalized = RemotePath.normalize(root)
        var items: [SyncFileMeta] = []
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if line.isEmpty { continue }
            let parts = line.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count == 3, let epoch = TimeInterval(parts[0]), let size = Int64(parts[1]) else { continue }
            let full = RemotePath.normalize(parts[2])
            guard let relative = RemotePath.relative(under: rootNormalized, full: full) else { continue }
            if SyncPlanner.shouldIgnore(relative) { continue }
            items.append(
                SyncFileMeta(
                    relativePath: relative,
                    size: size,
                    modified: Date(timeIntervalSince1970: epoch)
                )
            )
        }
        return items
    }

    public static func parseChecksums(_ output: String, root: String) -> [String: String] {
        let rootNormalized = RemotePath.normalize(root)
        var hashes: [String: String] = [:]
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = String(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let parts = line.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count == 2 else { continue }
            let hash = parts[0].lowercased()
            guard hash.allSatisfy(\.isHexDigit), hash.count >= 8 else { continue }
            var name = parts[1].trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("*") { name.removeFirst() }
            let full = name.hasPrefix("/") ? RemotePath.normalize(name) : RemotePath.join(rootNormalized, name)
            guard let relative = RemotePath.relative(under: rootNormalized, full: full) else { continue }
            if SyncPlanner.shouldIgnore(relative) { continue }
            hashes[SyncPlanner.syncKey(relative)] = hash
        }
        return hashes
    }

    public static func parseInterfaceAddresses(_ output: String) -> [InterfaceAddress] {
        var addresses: [InterfaceAddress] = []
        let pattern = #"(\d+):\s+(\S+)\s+inet\s+(\d+\.\d+\.\d+\.\d+)/(\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = output as NSString
        for match in regex.matches(in: output, range: NSRange(location: 0, length: ns.length)) {
            guard match.numberOfRanges >= 5 else { continue }
            let name = ns.substring(with: match.range(at: 2))
            let ip = ns.substring(with: match.range(at: 3))
            let prefix = Int(ns.substring(with: match.range(at: 4))) ?? 24
            addresses.append(InterfaceAddress(name: name, address: ip, prefix: prefix))
        }
        if addresses.isEmpty {
            return parseIPv4Addresses(output).map { InterfaceAddress(name: "", address: $0, prefix: 24) }
        }
        return addresses
    }

    public static func parseIPv4Addresses(_ output: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\b(?:(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\b"#) else {
            return []
        }
        let ns = output as NSString
        let matches = regex.matches(in: output, range: NSRange(location: 0, length: ns.length))
        var seen = Set<String>()
        var addresses: [String] = []
        for match in matches {
            let value = ns.substring(with: match.range)
            if value.hasPrefix("127.") || value.hasPrefix("0.") { continue }
            if value.hasSuffix(".255") || value.hasSuffix(".0") { continue }
            if seen.insert(value).inserted {
                addresses.append(value)
            }
        }
        return addresses
    }

    public static func parseProgressLine(_ line: String) -> TransferProgress? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }

        if let summary = parsePushSummary(trimmed) {
            return TransferProgress(percent: 100, bytes: summary.bytes, filesCompleted: summary.files)
        }

        // [ 42%] filename   or   [100%] filename
        if let percentText = firstMatch(in: trimmed, pattern: #"\[\s*(\d+)%\]"#) {
            let name = firstMatch(in: trimmed, pattern: #"\[\s*\d+%\]\s+(.+)$"#)?
                .trimmingCharacters(in: .whitespaces)
            return TransferProgress(percent: Int(percentText), fileName: name)
        }

        // [====] filename: 42%
        if let percentText = firstMatch(in: trimmed, pattern: #":\s*(\d+)%\s*$"#) {
            let name = firstMatch(in: trimmed, pattern: #"\]\s+(.+?):\s*\d+%"#)?
                .trimmingCharacters(in: .whitespaces)
            return TransferProgress(percent: Int(percentText), fileName: name)
        }

        return nil
    }

    static func sortEntries(_ entries: [FileEntry]) -> [FileEntry] {
        entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    static func stripAnsi(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\u001B\[[0-9;]*[A-Za-z]"#) else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }

    static func isPermissionToken(_ token: String) -> Bool {
        guard let first = token.first, "dl-bcsp".contains(first) else { return false }
        return token.count >= 5 && token.allSatisfy { $0.isASCII }
    }

    static func isMonthToken(_ token: String) -> Bool {
        ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"].contains(token)
    }

    static func isISODateToken(_ token: String) -> Bool {
        token.range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil
    }

    static func parseISODate(_ date: String, time: String) -> Date? {
        let clock = time.split(separator: ".").first.map(String.init) ?? time
        let stamp = "\(date) \(clock)"
        let formats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in formats {
            formatter.dateFormat = format
            if let value = formatter.date(from: stamp) {
                return value
            }
        }
        return nil
    }

    static func unquoteListingName(_ name: String) -> String {
        var result = name.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
        if result.hasPrefix("'") && result.hasSuffix("'") && result.count >= 2 {
            result = String(result.dropFirst().dropLast())
            result = result.replacingOccurrences(of: "'\\''", with: "'")
            result = result.replacingOccurrences(of: "\\'", with: "'")
        } else if result.hasPrefix("\"") && result.hasSuffix("\"") && result.count >= 2 {
            result = String(result.dropFirst().dropLast())
            result = result.replacingOccurrences(of: "\\\"", with: "\"")
        }
        return result
    }

    static func parseListingSize(_ token: String) -> Int64? {
        if let value = Int64(token) { return value }
        let trimmed = token.replacingOccurrences(of: ",", with: "").uppercased()
        let multipliers: [(String, Double)] = [
            ("K", 1024),
            ("M", 1024 * 1024),
            ("G", 1024 * 1024 * 1024),
            ("T", 1024 * 1024 * 1024 * 1024),
        ]
        for (suffix, factor) in multipliers where trimmed.hasSuffix(suffix) {
            let number = Double(trimmed.dropLast()) ?? Double(trimmed.dropLast().dropLast())
            if let number, number >= 0, number * factor < Double(Int64.max) {
                return Int64(number * factor)
            }
        }
        return nil
    }

    static func parseLsDate(month: String, day: String, timeOrYear: String) -> Date? {
        let currentYear = Calendar.current.component(.year, from: Date())
        let monthMap = [
            "Jan": 1, "Feb": 2, "Mar": 3, "Apr": 4, "May": 5, "Jun": 6,
            "Jul": 7, "Aug": 8, "Sep": 9, "Oct": 10, "Nov": 11, "Dec": 12,
        ]
        guard let monthNumber = monthMap[month], let dayNumber = Int(day) else { return nil }
        var components = DateComponents()
        components.month = monthNumber
        components.day = dayNumber
        if timeOrYear.contains(":") {
            let hm = timeOrYear.split(separator: ":")
            components.year = currentYear
            if hm.count >= 2 {
                components.hour = Int(hm[0])
                components.minute = Int(hm[1])
            }
        } else {
            components.year = Int(timeOrYear)
        }
        return Calendar.current.date(from: components)
    }

    private static func shouldTreatSymlinkAsDirectory(_ target: String?) -> Bool {
        guard let target else { return false }
        if target.hasSuffix("/") { return true }
        let knownDirs: Set<String> = [
            "roms", "bios", "saves", "screenshots", "themes", "music",
            "system", "cheats", "decorations", "userdata", "SHARE",
        ]
        let name = RemotePath.fileName(of: target)
        return knownDirs.contains(name)
    }

    private static func parseBlockCount(_ token: String) -> Int64 {
        if let value = Int64(token), value >= 0, value <= Int64.max / 1024 {
            // `df -k` reports 1K blocks.
            return value * 1024
        }
        return 0
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges >= 2,
              let swiftRange = Range(match.range(at: 1), in: text)
        else {
            return nil
        }
        return String(text[swiftRange])
    }
}
