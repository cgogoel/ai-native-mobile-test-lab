import Foundation

public struct LabStatus: Codable, Equatable, Sendable {
    public struct AccessPoint: Codable, Equatable, Sendable {
        public var configured: Bool, running: Bool
        public var ssid: String?
        public var adapter_available: Bool?
    }
    public var `protocol`: Int
    public var lab_user: String
    public var claude_signed_in: Bool
    public var remote_control: Bool
    public var access_point: AccessPoint
    public var phones: [Phone]
    public var tailscale_ip: String?
}

public struct Phone: Codable, Equatable, Identifiable, Sendable {
    public var name: String, type: String, serial: String
    public var mode: String?
    public var ip: String?
    public var port: String?
    public var extra: String?
    public var state: String
    public var decryption_verified: String?
    public var id: String { name }
    public var isAndroid: Bool { type == "android" }
    public var isConnected: Bool { state == "device" || state == "connected" }
    /// "hard" when the box can switch it fully off and on.
    public var power: String?
    public var switchable: Bool { power == "hard" }
    /// Set from lab-mcp: the folder a capture is writing to right now.
    public var capturing: String?

    /// From lab-mcp's list_phones, which needs no password.
    public init?(mcp j: JSONValue) {
        guard let name = j["name"]?.string, let type = j["type"]?.string, let serial = j["serial"]?.string else { return nil }
        self.name = name; self.type = type; self.serial = serial
        mode = j["capture_mode"]?.string; ip = j["ap_ip"]?.string; state = j["state"]?.string ?? "absent"
        port = j["wg_port"]?.int.map(String.init); extra = j["wda_bundle"]?.string
        capturing = j["capturing"]?.string; power = j["power"]?.string
    }
}

public struct BoxHealth: Equatable, Sendable {
    public var host = "", uptime = 0, load = 0.0, cores = 1, memoryUsed = 0, diskUsed = 0, needsReboot = false
    /// Changes when the box gets newer lab software.
    public var software = ""
    public var services: [String: Bool] = [:]

    public static let services = ["claude-rc": "Claude Remote Control", "ios-tunneld": "iPhone tunnel",
                                  "hostapd@labap0": "Wi-Fi access point"]
    public static let command = """
    echo host=$(hostname); echo uptime=$(cut -d. -f1 /proc/uptime); echo load=$(cut -d' ' -f1 /proc/loadavg); echo cores=$(nproc); \
    awk '/^MemTotal/{t=$2} /^MemAvailable/{a=$2} END{print "mem=" int((t-a)*100/t)}' /proc/meminfo; \
    df -P / | awk 'NR==2{print "disk=" int($5)}'; \
    for s in claude-rc ios-tunneld hostapd@labap0; do echo "svc:$s=$(systemctl is-active $s)"; done; \
    echo software=$(stat -c %Y:%s /opt/lab-mcp/server.py 2>/dev/null); \
    [ ! -e /var/run/reboot-required ] || echo reboot=1
    """

    public init?(_ text: String) {
        for line in text.split(separator: "\n") {
            let p = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard p.count == 2 else { continue }
            switch p[0] {
            case "host": host = p[1]
            case "uptime": uptime = Int(p[1]) ?? 0
            case "load": load = Double(p[1]) ?? 0
            case "cores": cores = Int(p[1]) ?? 1
            case "mem": memoryUsed = Int(p[1]) ?? 0
            case "disk": diskUsed = Int(p[1]) ?? 0
            case "reboot": needsReboot = true
            case "software": software = p[1]
            case let k where k.hasPrefix("svc:"): services[String(k.dropFirst(4))] = p[1] == "active"
            default: break
            }
        }
        if host.isEmpty { return nil }
    }
    public var uptimeText: String {
        let d = uptime / 86400, h = uptime % 86400 / 3600, m = uptime % 3600 / 60
        return d > 0 ? "\(d)d \(h)h" : h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }
}

/// How the box's software compares with GitHub, from `lab-setup --version`.
public struct BoxVersion: Equatable, Sendable {
    public enum State: String, Sendable { case current, behind, diverged, modified, unknown, unreachable
        /// The box's software is from before it could check.
        case tooOld }
    public static let command = "lab-setup --version --json"
    public var state: State
    public var installed = "", installedDate = "", latest = "", latestDate = "", message = ""
    public var behind = 0
    /// Titles of the newest changes the box doesn't have.
    public var changes: [String] = []

    public init?(_ r: CommandResult) {
        if r.status == 2, r.error.contains("--version") { state = .tooOld; return }
        guard let j = r.text.split(separator: "\n").lazy.compactMap({ JSONValue.parse(String($0)) }).first(where: { $0["event"]?.string == "version" }) else { return nil }
        state = State(rawValue: j["state"]?.string ?? "") ?? .unknown
        installed = j["installed"]?.string ?? ""; installedDate = j["installed_date"]?.string ?? ""
        latest = j["latest"]?.string ?? ""; latestDate = j["latest_date"]?.string ?? ""
        message = j["message"]?.string ?? ""; behind = j["behind"]?.int ?? 0
        changes = (j["changes"]?.array ?? []).compactMap(\.string)
    }
    public var canUpdate: Bool { [.behind, .diverged, .tooOld].contains(state) || state == .unknown && !latest.isEmpty }
    public var title: String {
        switch state {
        case .current, .modified: return "Latest version"
        case .behind: return behind == 1 ? "1 update on GitHub" : "\(behind) updates on GitHub"
        case .diverged: return "Not GitHub's version"
        case .unknown, .tooOld: return "Version not known"
        case .unreachable: return "Couldn't check GitHub"
        }
    }
    public var detail: String {
        let have = installed.isEmpty ? "" : "Installed: \(installed.prefix(7)), \(installedDate)."
        switch state {
        case .current: return behind == 0 ? have : have + " Newer changes on GitHub are only to the Mac app or the docs."
        case .modified: return have + " It was installed with changes made on the box."
        case .behind, .diverged: return have + " On GitHub: \(latest.prefix(7)), \(latestDate)."
        case .tooOld: return "The box's software is from before it could check. Update it once and this will work."
        case .unknown, .unreachable: return message
        }
    }
}

/// A phone's settings, as far as tests care about them.
public struct PhoneSettings: Equatable, Sendable {
    public struct Check: Equatable, Identifiable, Sendable {
        public var id: String, title: String, value: String, how: String
        /// nil when the phone doesn't say.
        public var ok: Bool?
        public var fixable: Bool
    }
    public var checks: [Check]
    /// Left in airplane mode by the box on purpose, so its settings aren't faults.
    public var parked: Bool
    public var fixed: [String]
    public init?(_ j: JSONValue?) {
        guard let list = j?["checks"]?.array else { return nil }
        checks = list.compactMap { c in
            guard let id = c["id"]?.string, let title = c["title"]?.string else { return nil }
            return Check(id: id, title: title, value: c["value"]?.string ?? "", how: c["how"]?.string ?? "", ok: c["ok"]?.bool, fixable: c["fixable"]?.bool ?? false)
        }
        parked = j?["parked"]?.bool ?? false
        fixed = (j?["fixed"]?.array ?? []).compactMap(\.string)
    }
    public var wrong: [Check] { parked ? [] : checks.filter { $0.ok == false } }
}

/// Things you can do to a phone from its card.
public enum PhoneCommand: String, CaseIterable, Identifiable, Sendable {
    case start, stop, reboot, resetBrowser, startFrida, stopCapture
    public var id: String { rawValue }

    public func title(_ p: Phone) -> String {
        switch self {
        case .start: return !p.isConnected ? "Turn On" : p.isAndroid ? "Wake" : "Start UI Control"
        case .stop: return p.switchable ? "Turn Off" : "Park"
        case .reboot: return "Restart"
        case .resetBrowser: return p.isAndroid ? "Reset Chrome" : "Reset Safari"
        case .startFrida: return "Start Frida"
        case .stopCapture: return "Stop Capture"
        }
    }
    public func applies(to p: Phone) -> Bool {
        switch self {
        case .start: return p.isConnected || p.switchable || p.isAndroid
        case .stop: return p.isConnected && (p.isAndroid || p.switchable)
        case .startFrida: return p.isAndroid && p.isConnected
        case .reboot, .resetBrowser: return p.isConnected
        case .stopCapture: return p.capturing != nil
        }
    }
    /// What to ask before doing it, for the ones that lose something.
    public func warning(_ p: Phone) -> String? {
        switch self {
        case .resetBrowser:
            return p.isAndroid ? "This clears all of Chrome's data on \(p.name), including saved sign-ins."
                               : "This clears Safari's history, website data and tabs on \(p.name)."
        case .reboot: return "\(p.name) will be unavailable for about a minute."
        default: return nil
        }
    }

    public enum Work: Equatable, Sendable { case tool(String, [String: JSONValue]), shell(String) }
    public func work(_ p: Phone) -> Work {
        let n: [String: JSONValue] = ["phone_name": .string(p.name)]
        switch self {
        case .start: return .tool(p.isAndroid || !p.isConnected ? "start_phone" : "start_wda", n)
        case .stop: return .tool("stop_phone", n)
        case .startFrida: return .tool("start_frida", n)
        case .stopCapture: return .tool("stop_capture", n)
        case .resetBrowser:
            return p.isAndroid ? .tool("reset_app", n.merging(["app_id": .string("com.android.chrome")]) { a, _ in a })
                               : .tool("reset_safari", n)
        case .reboot:
            return .shell(p.isAndroid ? "adb -s \(shellQuote(p.serial)) reboot"
                                      : "pymobiledevice3 diagnostics restart --udid \(shellQuote(p.serial))")
        }
    }
}

/// Things you can do to the box. All need your password there.
public enum BoxCommand: String, CaseIterable, Identifiable, Sendable {
    case restartRemoteControl, restartAccessPoint, reboot, shutDown
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .restartRemoteControl: return "Restart Claude Remote Control"
        case .restartAccessPoint: return "Restart Wi-Fi Access Point"
        case .reboot: return "Restart Box"
        case .shutDown: return "Shut Down Box"
        }
    }
    public var warning: String? {
        switch self {
        case .reboot: return "Any running test stops. The box is back in about a minute."
        case .shutDown: return "Any running test stops. You'll have to turn the box on by hand."
        case .restartAccessPoint: return "Phones lose their Wi-Fi for a few seconds, which breaks a running capture."
        case .restartRemoteControl: return "Claude sessions running on the box are interrupted."
        }
    }
    /// -S reads the password from stdin, so it never appears in a command line.
    public var shell: String {
        switch self {
        case .restartRemoteControl: return "sudo -S systemctl restart claude-rc"
        case .restartAccessPoint: return "sudo -S systemctl restart hostapd@labap0 dnsmasq"
        case .reboot: return "sudo -S systemctl reboot"
        case .shutDown: return "sudo -S systemctl poweroff"
        }
    }
}
