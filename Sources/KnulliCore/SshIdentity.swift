import Foundation

public enum SshIdentity {

    public static func supportDirectory(fileManager: FileManager = .default) throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let folder = base.appendingPathComponent("KnulliConnector/ssh", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    public static func privateKeyURL(fileManager: FileManager = .default) throws -> URL {
        let url = try supportDirectory(fileManager: fileManager).appendingPathComponent("id_ed25519")
        if !fileManager.fileExists(atPath: url.path) {
            let result = try FoundationProcessRunner().runSyncForIdentity(
                arguments: ["-q", "-t", "ed25519", "-N", "", "-C", "knulli-connector", "-f", url.path]
            )
            if !result.succeeded {
                throw ConnectorError.adbFailed(result.combinedOutput)
            }
        }
        return url
    }

    public static func publicKeyLine(fileManager: FileManager = .default) throws -> String {
        let url = try privateKeyURL(fileManager: fileManager).appendingPathExtension("pub")
        let text = try String(contentsOf: url, encoding: .utf8)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func knownHostsURL(fileManager: FileManager = .default) throws -> URL {
        try supportDirectory(fileManager: fileManager).appendingPathComponent("paired_host")
    }

    // Read only public output over the physical USB transport. The private host key stays on the device.
    public static let hostKeyCommand = """
    for file in /userdata/system/ssh/dropbear_ed25519_host_key /etc/dropbear/dropbear_ed25519_host_key; do
        if [ -s "$file" ]; then dropbearkey -y -f "$file" 2>/dev/null && exit 0; fi
    done
    cat /etc/ssh/ssh_host_ed25519_key.pub 2>/dev/null
    """

    public static func publicKey(in output: String) throws -> String {
        let keys = output.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 2, fields[0] == "ssh-ed25519",
                  let data = Data(base64Encoded: String(fields[1])), data.count == 51,
                  data.starts(with: [0, 0, 0, 11] + Array("ssh-ed25519".utf8) + [0, 0, 0, 32]) else { return nil }
            return "ssh-ed25519 \(fields[1])"
        }
        guard keys.count == 1 else {
            throw ConnectorError.adbFailed("Could not identify a unique Ed25519 key. Enable SSH and pair again over USB.")
        }
        return keys[0]
    }

    public static func authorizeCommand(publicKey: String) throws -> String {
        let key = try self.publicKey(in: publicKey)
        return """
        set -e
        umask 077
        home=$(awk -F: '$1 == "root" {print $6}' /etc/passwd)
        case "$home" in /root|/userdata/system) ;; *) exit 1 ;; esac
        dir="$home/.ssh"
        keys="$dir/authorized_keys"
        [ ! -L "$dir" ] && [ ! -L "$keys" ] || exit 1
        mkdir -p "$dir"
        if ! grep -qF '\(key)' "$keys" 2>/dev/null; then
            printf '\\n%s\\n' '\(key) knulli-connector' >> "$keys"
        fi
        grep -qF '\(key)' "$keys"
        """
    }

}

extension FoundationProcessRunner {
    func runSyncForIdentity(arguments: [String]) throws -> ProcessResult {
        let sshKeygen = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        return try FoundationProcessRunner.runSync(
            executable: sshKeygen,
            arguments: arguments,
            timeout: 10,
            onOutput: nil,
            environment: nil
        )
    }
}
