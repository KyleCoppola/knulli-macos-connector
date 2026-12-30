import Darwin
import Foundation

public enum DeviceAgent {
    /// Knulli's own info popup. EmulationStation accepts this on the handheld itself.
    /// A game hides the menu, so the popup is sent only while the menu is up. Otherwise it prints `held`.
    public static func toastCommand(message: String) -> String {
        let safe = String(message.compactMap { character -> Character? in
            if character.isLetter || character.isNumber || character == " " || character == "/" || character == "." || character == "-" || character == ":" {
                return character
            }
            return nil
        })
        let text = safe.isEmpty ? "Syncing saves" : safe
        return """
        code=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 2 --max-time 2 http://127.0.0.1:1234/runningGame || true)
        if [ "$code" != "201" ]; then
          echo held
          exit 0
        fi
        python3 -c 'import urllib.request,sys; urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:1234/notify", data=sys.argv[1].encode(), method="POST"), timeout=2)' '\(text)' >/dev/null 2>&1 || true
        echo shown
        """
    }

    /// One handheld toast for saves that have not been shown yet.
    /// EmulationStation stacks every popup, and it cannot remove one, so unseen results stay here until the menu is up.
    public struct HandheldToastQueue: Equatable, Sendable {
        public static let syncing = "Syncing saves. Keep the device on"
        public static let problem = "Save sync hit a problem. Keep the device on"
        public static let current = "Saves are up to date. Safe to turn off"

        public static func synced(_ files: Int) -> String {
            let noun = files == 1 ? "1 file" : "\(files) files"
            return "Synced \(noun). Safe to turn off"
        }

        private var syncingNow = false
        private var failed = false
        private var unseenCopied = 0
        private var upToDate = false
        private var posted: String?

        public init() {}

        public mutating func beginSync() {
            syncingNow = true
            failed = false
            upToDate = false
            posted = nil
        }

        public mutating func endSync(copied: Int, failed: Bool) {
            syncingNow = false
            if failed {
                self.failed = true
                upToDate = false
                return
            }
            self.failed = false
            if copied > 0 {
                unseenCopied += copied
                upToDate = false
            } else if unseenCopied == 0 {
                upToDate = true
            }
        }

        public mutating func cancelSync() {
            syncingNow = false
        }

        public func pendingMessage() -> String? {
            if syncingNow { return Self.syncing }
            if failed { return Self.problem }
            if unseenCopied > 0 { return Self.synced(unseenCopied) }
            if upToDate { return Self.current }
            return nil
        }

        public func shouldPost() -> Bool {
            guard let message = pendingMessage() else { return false }
            return message != posted
        }

        public mutating func markPosted() {
            posted = pendingMessage()
            if syncingNow { return }
            unseenCopied = 0
            upToDate = false
            failed = false
        }
    }

    public enum SyncLamp: String, Sendable {
        case working
        case finished
        case restore
    }

    /// Shows sync on the handheld lamp. RGB sticks cycle red, yellow, and green.
    /// The RG34XX power lamp only switches on and off, so that one blinks.
    public static func ledCommand(_ lamp: SyncLamp) -> String {
        """
        ACTION=\(lamp.rawValue)
        LED=/sys/class/power_supply/axp2202-battery/work_led
        DIR=/var/run/knulli-sync-led
        umask 077
        [ ! -L "$DIR" ] && mkdir -p "$DIR" || exit 1
        PID=$DIR/pid
        MODE=$DIR/mode

        owns_process() {
            case "$1" in ''|0|1|*[!0-9]*) return 1 ;; esac
            [ "$1" != "$$" ] && grep -qF "$2" "/proc/$1/cmdline" 2>/dev/null
        }

        stop_loop() {
            if [ -f "$PID" ]; then
                pid=$(cat "$PID")
                owns_process "$pid" KNULI_LED_LOOP && kill -9 "$pid" 2>/dev/null
                sleep 0.05
                rm -f "$PID"
            fi
        }

        capture_power() {
            mode=$(cat /var/run/led_state 2>/dev/null || echo 0)
            case "$mode" in
                2) echo 0 > "$DIR/level" ;;
                1)
                    code=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 2 --max-time 2 http://127.0.0.1:1234/runningGame || true)
                    if [ "$code" = "201" ]; then echo 1 > "$DIR/level"; else echo 0 > "$DIR/level"; fi
                    ;;
                *) echo 1 > "$DIR/level" ;;
            esac
        }

        find_pair() {
            red=""
            green=""
            for d in /sys/class/leds/*; do
                [ -d "$d" ] || continue
                name=$(basename "$d" | tr 'A-Z' 'a-z')
                case "$name" in
                    *red*) [ -z "$red" ] && red=$d ;;
                    *green*) [ -z "$green" ] && green=$d ;;
                esac
            done
            [ -n "$red" ] && [ -n "$green" ]
        }

        apply_power() {
            level=$(cat "$DIR/level" 2>/dev/null || echo 1)
            echo "$level" > "$LED"
            rm -f "$DIR/level"
        }

        resume_rgb() {
            if [ -f "$DIR/rgb.pid" ]; then
                rgbpid=$(cat "$DIR/rgb.pid")
                owns_process "$rgbpid" knulli-rgb-led-daemon && kill -CONT "$rgbpid" 2>/dev/null
                rm -f "$DIR/rgb.pid"
            fi
        }

        flash_green_rgb() {
            i=0
            while [ "$i" -lt 3 ]; do
                knulli-rgb-led 1 80 0 255 0 0 255 0 >/dev/null 2>&1 || true
                sleep 0.22
                knulli-rgb-led 0 >/dev/null 2>&1 || true
                sleep 0.16
                i=$((i + 1))
            done
        }

        flash_pair() {
            i=0
            while [ "$i" -lt 3 ]; do
                echo 0 > "$red/brightness"
                echo 1 > "$green/brightness"
                sleep 0.22
                echo 0 > "$green/brightness"
                sleep 0.16
                i=$((i + 1))
            done
        }

        flash_power() {
            i=0
            while [ "$i" -lt 3 ]; do
                echo 1 > "$LED"
                sleep 0.22
                echo 0 > "$LED"
                sleep 0.16
                i=$((i + 1))
            done
        }

        case "$ACTION" in
        working)
            stop_loop
            if knulli-board-capability rgb >/dev/null 2>&1 && [ -f /var/run/knulli-rgb-led-daemon.led.pid ] && command -v knulli-rgb-led >/dev/null 2>&1; then
                rgbpid=$(cat /var/run/knulli-rgb-led-daemon.led.pid)
                owns_process "$rgbpid" knulli-rgb-led-daemon || exit 0
                echo "$rgbpid" > "$DIR/rgb.pid"
                kill -STOP "$rgbpid" 2>/dev/null || exit 0
                echo rgb > "$MODE"
                sh -c ': KNULI_LED_LOOP; trap "" HUP
        while true; do
            knulli-rgb-led 1 80 255 0 0 255 0 0 >/dev/null 2>&1
            sleep 0.12
            knulli-rgb-led 1 80 255 255 0 255 255 0 >/dev/null 2>&1
            sleep 0.12
            knulli-rgb-led 1 80 0 255 0 0 255 0 >/dev/null 2>&1
            sleep 0.12
            knulli-rgb-led 1 80 255 255 0 255 255 0 >/dev/null 2>&1
            sleep 0.12
        done' >/dev/null 2>&1 &
                echo $! > "$PID"
                exit 0
            fi
            if find_pair; then
                red_level=$(cat "$red/brightness" 2>/dev/null || echo 0)
                green_level=$(cat "$green/brightness" 2>/dev/null || echo 0)
                echo none > "$red/trigger" 2>/dev/null || true
                echo none > "$green/trigger" 2>/dev/null || true
                printf '%s %s\\n%s %s\\n' "$red" "$red_level" "$green" "$green_level" > "$DIR/pair"
                echo pair > "$MODE"
                red="$red" green="$green" sh -c ': KNULI_LED_LOOP; trap "" HUP
        while true; do
            echo 1 > "$red/brightness"; echo 0 > "$green/brightness"; sleep 0.09
            echo 1 > "$red/brightness"; echo 1 > "$green/brightness"; sleep 0.09
            echo 0 > "$red/brightness"; echo 1 > "$green/brightness"; sleep 0.09
            echo 1 > "$red/brightness"; echo 1 > "$green/brightness"; sleep 0.09
        done' >/dev/null 2>&1 &
                echo $! > "$PID"
                exit 0
            fi
            if [ -e "$LED" ]; then
                capture_power
                echo power > "$MODE"
                sh -c ': KNULI_LED_LOOP; trap "" HUP
        LED=/sys/class/power_supply/axp2202-battery/work_led
        while true; do
            echo 1 > "$LED"
            sleep 0.08
            echo 0 > "$LED"
            sleep 0.08
        done' >/dev/null 2>&1 &
                echo $! > "$PID"
            fi
            ;;
        finished|restore)
            stop_loop
            kind=$(cat "$MODE" 2>/dev/null || echo power)
            if [ "$kind" = rgb ]; then
                if [ "$ACTION" = finished ]; then
                    flash_green_rgb
                fi
                rm -f "$MODE"
                resume_rgb
                exit 0
            fi
            if [ "$kind" = pair ] && find_pair; then
                if [ "$ACTION" = finished ]; then
                    flash_pair
                fi
                if [ -f "$DIR/pair" ]; then
                    while read -r path level; do
                        if [ "$path" = "$red" ] || [ "$path" = "$green" ]; then echo "$level" > "$path/brightness"; fi
                    done < "$DIR/pair"
                    rm -f "$DIR/pair"
                fi
                rm -f "$MODE"
                exit 0
            fi
            if [ -e "$LED" ]; then
                if [ "$ACTION" = finished ]; then
                    flash_power
                fi
                apply_power
            fi
            rm -f "$MODE"
            ;;
        esac
        exit 0
        """
    }

    public static func chooseLanIP(device: [InterfaceAddress], mac: [InterfaceAddress]) -> String? {
        let usable = device.filter(isUsefulInterface)
        let reachable = usable.filter { deviceAddress in
            mac.contains { sharesSubnet(deviceAddress, $0) }
        }
        return reachable.max(by: { interfaceScore($0.name) < interfaceScore($1.name) })?.address
    }

    public static func sharesSubnet(_ lhs: InterfaceAddress, _ rhs: InterfaceAddress) -> Bool {
        let bits = min(lhs.prefix, rhs.prefix)
        guard bits > 0, let left = ipv4Value(lhs.address), let right = ipv4Value(rhs.address) else { return false }
        if bits >= 32 { return left == right }
        let mask = UInt32.max << (32 - bits)
        return (left & mask) == (right & mask)
    }

    public static func isUsefulInterface(_ address: InterfaceAddress) -> Bool {
        let name = address.name.lowercased()
        if name == "lo" || name.hasPrefix("docker") || name.hasPrefix("usb") || name.hasPrefix("rndis") { return false }
        if name.hasPrefix("tailscale") || name.hasPrefix("zt") || name.hasPrefix("awdl") { return false }
        if address.address.hasPrefix("127.") || address.address.hasPrefix("169.254.") || address.address.hasPrefix("0.") { return false }
        return true
    }

    private static func interfaceScore(_ name: String) -> Int {
        let lowered = name.lowercased()
        if lowered.hasPrefix("wlan") || lowered.hasPrefix("wifi") || lowered.hasPrefix("wl") { return 100 }
        if lowered.hasPrefix("eth") { return 50 }
        if lowered.hasPrefix("en") { return 40 }
        return 10
    }

    public static func isIPv4(_ address: String) -> Bool {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            guard let number = UInt8(part) else { return false }
            return String(number) == part
        }
    }

    private static func ipv4Value(_ address: String) -> UInt32? {
        guard isIPv4(address) else { return nil }
        let parts = address.split(separator: ".").compactMap { UInt32($0) }
        guard parts.count == 4, parts.allSatisfy({ $0 < 256 }) else { return nil }
        return (parts[0] << 24) | (parts[1] << 16) | (parts[2] << 8) | parts[3]
    }
}

public struct InterfaceAddress: Equatable, Sendable {
    public var name: String
    public var address: String
    public var prefix: Int

    public init(name: String, address: String, prefix: Int = 24) {
        self.name = name
        self.address = address
        self.prefix = prefix
    }
}

public enum HostNetwork {
    public static func interfaces() -> [InterfaceAddress] {
        var addresses: [InterfaceAddress] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(first) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let interface = current.pointee
            if let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                let ip = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                let prefix = netmaskPrefix(interface.ifa_netmask)
                if !ip.isEmpty {
                    addresses.append(InterfaceAddress(name: name, address: ip, prefix: prefix))
                }
            }
            pointer = interface.ifa_next
        }
        return addresses
    }

    public static func primary() -> InterfaceAddress? {
        let useful = interfaces().filter(DeviceAgent.isUsefulInterface)
        return useful.max(by: { score($0) < score($1) })
    }

    private static func score(_ address: InterfaceAddress) -> Int {
        var value = 0
        if address.address.hasPrefix("192.168.") { value += 30 }
        if address.address.hasPrefix("10.") { value += 20 }
        if address.name.hasPrefix("en") { value += 5 }
        return value
    }

    private static func netmaskPrefix(_ mask: UnsafeMutablePointer<sockaddr>?) -> Int {
        guard let mask, mask.pointee.sa_family == UInt8(AF_INET) else { return 24 }
        let raw = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
        let value = UInt32(bigEndian: raw)
        var bits = 0
        var probe: UInt32 = 1 << 31
        while probe > 0, (value & probe) != 0 {
            bits += 1
            probe >>= 1
        }
        return bits == 0 ? 24 : bits
    }
}
