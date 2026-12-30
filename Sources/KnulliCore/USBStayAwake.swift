import Foundation

public enum RemoteFileProbe {
    public static func command(for path: String) -> String {
        let quoted = RemotePath.quoteForShell(path)
        return "if test -f \(quoted); then echo KNULI_YES; else echo KNULI_NO; fi"
    }

    public static func existsCommand(for path: String) -> String {
        let quoted = RemotePath.quoteForShell(path)
        return "if test -e \(quoted); then echo KNULI_YES; else echo KNULI_NO; fi"
    }

    /// This adbd reports exit code 0 for every shell command, so presence has to be read from stdout.
    public static func isPresent(_ stdout: String) -> Bool {
        let text = stdout.replacingOccurrences(of: "\r", with: "")
        return text.contains("KNULI_YES") && !text.contains("KNULI_NO")
    }
}

public enum USBStayAwake {
    public static let pausePath = "/var/run/battery-saver/knulli-connector.pause"
    public static let pidPath = "/var/run/battery-saver/knulli-connector.pid"
    public static let wakeLockName = "knulli-connector"

    public static let holdCommand = """
    : KNULI_STAY_AWAKE
    mkdir -p /var/run/battery-saver
    echo $$ > /var/run/battery-saver/knulli-connector.pid
    P=/var/run/battery-saver/knulli-connector.pause
    L=knulli-connector
    release_stay_awake() {
      rm -f "$P" /var/run/battery-saver/knulli-connector.pid
      echo "$L" > /sys/power/wake_unlock 2>/dev/null || true
    }
    trap release_stay_awake HUP TERM INT EXIT
    touch "$P"
    echo "$L" > /sys/power/wake_lock 2>/dev/null || true
    while true; do
      S=$(cat /sys/class/android_usb/android0/state 2>/dev/null || true)
      [ "$S" = CONFIGURED ] || exit 0
      touch "$P"
      sleep 2
    done
    """

    public static let releaseCommand = """
    PIDFILE=/var/run/battery-saver/knulli-connector.pid
    if [ -f "$PIDFILE" ]; then
      PID=$(cat "$PIDFILE" 2>/dev/null || true)
      case "$PID" in ''|0|1|*[!0-9]*) PID=invalid ;; esac
      CMD=$(tr '\\0' ' ' < "/proc/$PID/cmdline" 2>/dev/null || true)
      case "$CMD" in
        *KNULI_STAY_AWAKE*) kill -9 "$PID" 2>/dev/null || true ;;
      esac
      rm -f "$PIDFILE"
    fi
    rm -f /var/run/battery-saver/knulli-connector.pause
    echo knulli-connector > /sys/power/wake_unlock 2>/dev/null || true
    """
}

public final class USBStayAwakeSession: @unchecked Sendable {
    public static let shared = USBStayAwakeSession()

    private let lock = NSLock()
    private var process: Process?
    private var adbURL: URL?
    private var serial: String?

    public func start(adbURL: URL, serial: String) {
        lock.lock()
        let same = process?.isRunning == true && self.serial == serial && self.adbURL == adbURL
        lock.unlock()
        if same { return }
        stopLocal()
        releaseRemote(adbURL: adbURL, serial: serial)
        let process = Process()
        process.executableURL = adbURL
        process.arguments = ["-s", serial, "shell", USBStayAwake.holdCommand]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return
        }
        lock.lock()
        self.process = process
        self.adbURL = adbURL
        self.serial = serial
        lock.unlock()
    }

    public func stopLocal() {
        lock.lock()
        let process = self.process
        self.process = nil
        lock.unlock()
        if process?.isRunning == true {
            process?.terminate()
        }
    }

    public func stopAndRelease() {
        let adbURL: URL?
        let serial: String?
        lock.lock()
        adbURL = self.adbURL
        serial = self.serial
        self.adbURL = nil
        self.serial = nil
        let process = self.process
        self.process = nil
        lock.unlock()
        if process?.isRunning == true {
            process?.terminate()
        }
        if let adbURL, let serial {
            releaseRemote(adbURL: adbURL, serial: serial)
        }
    }

    private func releaseRemote(adbURL: URL, serial: String) {
        let process = Process()
        process.executableURL = adbURL
        process.arguments = ["-s", serial, "shell", USBStayAwake.releaseCommand]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        let deadline = Date().addingTimeInterval(4)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
        }
    }
}
