import Foundation

public enum OSRestoreLocation {
    public static let missingFolderMessage = "Choose or create a Mac backup folder before an OS restore point can be saved."

    public static let firmwareCandidates = [
        "/boot/boot/batocera",
        "/boot/batocera",
    ]

    public static let settingsCopies: [(fileName: String, paths: [String])] = [
        ("batocera-boot.conf", ["/boot/boot/batocera-boot.conf", "/boot/batocera-boot.conf"]),
        ("batocera.conf", ["/userdata/system/batocera.conf"]),
        ("es_settings.cfg", ["/userdata/system/configs/emulationstation/es_settings.cfg"]),
    ]

    public static func isMissingFile(_ text: String) -> Bool {
        text.lowercased().contains("does not exist")
    }

    public static func folderName(
        device: String,
        version: String,
        date: Date,
        calendar: Calendar = .current
    ) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let year = parts.year ?? 1970
        let month = parts.month ?? 1
        let day = parts.day ?? 1
        let stamp = String(format: "%04d-%02d-%02d", year, month, day)
        let devicePart = token(device, fallback: "KNULLI")
        let versionPart = token(version, fallback: "unknown")
        return "OS Restore \(stamp) \(devicePart) \(versionPart)"
    }

    public static func url(macBackupFolder: URL?, device: String, version: String, date: Date = Date()) -> URL? {
        guard let macBackupFolder else { return nil }
        return macBackupFolder.appendingPathComponent(
            folderName(device: device, version: version, date: date),
            isDirectory: true
        )
    }

    public static func uniqueName(_ base: String, existing: Set<String>) -> String {
        if !existing.contains(base) { return base }
        var number = 2
        while existing.contains("\(base) \(number)") {
            number += 1
        }
        return "\(base) \(number)"
    }

    public static func readme(device: String, version: String, firmwarePath: String) -> String {
        """
        KNULLI OS restore point
        Device: \(device)
        Version: \(version)
        Firmware source: \(firmwarePath)

        This folder is the previous OS image and the settings files that were on the handheld.
        This is not a full card backup. Back up games, saves and themes separately.
        Do not flash this file as a disk image. Check board and firmware compatibility before manual recovery.
        """
    }

    private static func token(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        var result = ""
        var pendingDash = false
        for character in trimmed {
            if character.isLetter || character.isNumber || character == "." || character == "-" {
                if pendingDash, !result.isEmpty, result.last != "-" {
                    result.append("-")
                }
                pendingDash = false
                result.append(character)
            } else {
                pendingDash = true
            }
        }
        let cleaned = result.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        return cleaned.isEmpty ? fallback : cleaned
    }
}
